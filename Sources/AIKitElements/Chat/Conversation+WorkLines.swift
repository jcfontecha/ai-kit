import SwiftUI
import AIKit

/// A turn's work in the words of the app, for `conversationWorkLines(_:)`.
public struct ConversationWork: Equatable, Sendable {
  public enum Style: Sendable {
    case lines
    /// One disclosure with the latest activity, then the completed summary.
    case oneLine
  }

  public struct PreviewContext: Sendable {
    /// Nil while waiting for the assistant's first message.
    public let messageID: String?
    public let line: Line
    /// The header's stretch of work, or just this line inside the disclosure.
    public let lines: [Line]
    public let isCurrent: Bool
    /// True in the opened list, never in the header itself.
    public let isExpanded: Bool
  }

  /// One thing the turn did or is doing.
  public struct Line: Equatable, Sendable {
    /// What it says while it is the last one: "Making slide 4".
    public var text: String
    /// What it says once something follows it, when that differs: "Making 6 slides".
    public var finished: String?
    /// What became of it, at the end of its line in the opened list: "Didn't work".
    public var note: String?
    /// It says that the turn goes on and nothing else ("Thinking"). The line after it takes its place, and it is never
    /// in the opened list.
    public var isPassing: Bool
    /// Contributing tool call IDs and the app's item IDs, in source order.
    public var calls: [String]
    public var itemIDs: [String]

    public init(
      _ text: String, finished: String? = nil, note: String? = nil, isPassing: Bool = false,
      calls: [String] = [], itemIDs: [String] = []
    ) {
      self.text = text
      self.finished = finished
      self.note = note
      self.isPassing = isPassing
      self.calls = calls
      self.itemIDs = itemIDs
    }
  }

  /// In the order they began. The last one is what the turn does now.
  public var lines: [Line]
  /// Someone stopped the turn: its header says "Stopped after 19s".
  public var isStopped: Bool
  /// When the turn began and ended, where the app keeps that. A turn this conversation saw from its start is timed here.
  public var started: Date?
  public var ended: Date?
  /// A completed turn's summary in place of its duration.
  public var title: String?
  public var style: Style
  /// The current line is waiting for someone, not actively working.
  public var isWaiting: Bool

  public init(
    lines: [Line], isStopped: Bool = false, started: Date? = nil, ended: Date? = nil,
    title: String? = nil, style: Style = .lines, isWaiting: Bool = false
  ) {
    self.lines = lines
    self.isStopped = isStopped
    self.started = started
    self.ended = ended
    self.title = title
    self.style = style
    self.isWaiting = isWaiting
  }
}

struct ConversationWorkReader: @unchecked Sendable {
  var work: (_ reply: ChatMessage?) -> ConversationWork
}

private struct ConversationWorkKey: EnvironmentKey {
  static let defaultValue: ConversationWorkReader? = nil
}

private struct TurnWorkKey: EnvironmentKey {
  static let defaultValue: TurnWork? = nil
}

private struct WorkLinePreview: Sendable {
  let render: @MainActor (ConversationWork.PreviewContext) -> AnyView
}

extension EnvironmentValues {
  @Entry fileprivate var workLinePreview: WorkLinePreview? = nil

  var conversationWork: ConversationWorkReader? {
    get { self[ConversationWorkKey.self] }
    set { self[ConversationWorkKey.self] = newValue }
  }

  /// The work of the message being drawn.
  var turnWork: TurnWork? {
    get { self[TurnWorkKey.self] }
    set { self[TurnWorkKey.self] = newValue }
  }
}

public extension View {
  /// Adds the app's artwork to a one-line header and to the steps inside its disclosure.
  func conversationWorkLinePreview<Preview: View>(
    @ViewBuilder _ preview: @escaping @MainActor (ConversationWork.PreviewContext) -> Preview
  ) -> some View {
    environment(\.workLinePreview, WorkLinePreview { context in AnyView(preview(context)) })
  }

  /// Shows a turn's work as plain lines in the app's own words, for a chat whose people don't want to follow the tools.
  ///
  /// The lines are there from the moment a message is sent, each under the last, with a circular loader after the one
  /// going on. The last four show. After a minute the time so far stands beside that one. At the reply's first words they
  /// fold into the `Worked for …` header, which opens to all of them. When a turn goes back to work after some words, its
  /// lines come below those words; the next words fold everything before them. What isn't work or words, such as a `data-*`
  /// part, always stays in sight.
  ///
  /// Tool calls and reasoning aren't drawn themselves. Without this modifier a conversation draws them as
  /// `ChatTheme.Tool.defaultGrouping` says.
  ///
  /// Approvals aren't handled yet: a call waiting for the person's approval is drawn, but the lines go on as if the turn
  /// were working.
  ///
  /// ```swift
  /// Conversation(messages: chat.messages, status: chat.status)
  ///   .conversationWorkLines { reply in
  ///     .init(lines: reply.map(lines) ?? [.init("Thinking", isPassing: true)])
  ///   }
  /// ```
  ///
  /// - Parameter work: The work in a stretch of a reply, or in nil while there is none, also when the turn was stopped
  ///   before it had one. A reply that says something and goes on working has several stretches, each asked for by itself.
  func conversationWorkLines(_ work: @escaping (_ reply: ChatMessage?) -> ConversationWork) -> some View {
    environment(\.conversationWork, ConversationWorkReader(work: work))
  }
}

/// How a message shows its turn's work: which of its parts are lines, and what its header opens to.
struct TurnWork: Equatable {
  enum Entry: Equatable {
    case line(ConversationWork.Line)
    /// What the turn said on the way.
    case words(String)
  }

  static let partType = "data-aikit-work"
  /// The row of a turn that has no reply yet.
  static let rowID = "aikit.conversation.work"
  static let shownLines = 4

  /// The message that asked for it, which is there before the reply is.
  var key: String
  var messageID: String?
  var style: ConversationWork.Style = .lines
  var title: String?
  var isWaiting = false
  /// The lines of each stretch, by the place of its part in the message.
  var stretches: [Int: [ConversationWork.Line]] = [:]
  /// The stretch going on.
  var going: Int?
  /// The words that went into the header, by the place of their part.
  var folded: Set<Int> = []
  var showsHeader = false
  var entries: [Entry] = []
  /// Something shows below the first stretch or the header.
  var hasMore = false
  /// The first words of the reply, by the place of their part. Nil while the turn works below them.
  var replyPlace: Int?
  var isRunning = false
  var isStopped = false
  /// The message as it came. Folding is only for drawing: its words are copied and cited whole.
  var parts: [ChatMessagePart] = []
  var started: Date?
  var ended: Date?

  var currentLine: ConversationWork.Line? { going.flatMap { stretches[$0]?.last } }

  var headerPreview: ConversationWork.PreviewContext? {
    let lines: [ConversationWork.Line]
    if let going {
      lines = stretches[going] ?? []
    } else {
      guard let last = stretches.keys.filter({ stretches[$0]?.contains { !$0.isPassing } == true }).max() else { return nil }
      lines = stretches[last]?.filter { !$0.isPassing } ?? []
    }
    guard let line = lines.last else { return nil }
    return .init(messageID: messageID, line: line, lines: lines, isCurrent: going != nil, isExpanded: false)
  }

  static func part(_ place: Int) -> ChatMessagePart {
    .data(.init(type: partType, id: String(place), data: .null))
  }

  func isFolded(_ part: AssistantGroupedPart) -> Bool {
    folded.contains { part.id == "part-\($0)" }
  }

  /// The room above a part. The header and the stretches bring their own, and what has closed leaves none.
  func topSpacing(
    at index: Int, in parts: [AssistantGroupedPart],
    between: (_ previous: AssistantGroupedPart.Kind, _ current: AssistantGroupedPart.Kind) -> CGFloat
  ) -> CGFloat {
    func isStretch(_ part: AssistantGroupedPart) -> Bool {
      if case .data(Self.partType, _, _) = part.kind { true } else { false }
    }
    guard !isStretch(parts[index]),
          let above = parts[..<index].last(where: { !isFolded($0) && (!isStretch($0) || $0.id == "part-0") }), !isStretch(above) else { return 0 }
    return between(above.kind, parts[index].kind)
  }

  /// The messages with a part for each stretch of work instead of the work itself, and what those parts show.
  ///
  /// A part keeps its place in the message for as long as it lives, whatever comes or goes around it, so that it moves
  /// rather than being drawn again.
  /// - Parameter splitting: The `data-*` parts that work goes on below, as it does below words.
  static func display(
    _ messages: [ChatMessage], status: ChatStatus, splitting: Set<String> = [], visibleTools: Set<String> = [],
    work: (_ reply: ChatMessage?) -> ConversationWork
  ) -> (messages: [ChatMessage], turns: [String: TurnWork]) {
    var turns: [String: TurnWork] = [:]
    let isBusy = status == .submitted || status == .streaming
    var shown: [ChatMessage] = []
    for (index, message) in messages.enumerated() {
      guard message.role == .assistant else {
        shown.append(message)
        continue
      }
      let key = index > 0 ? messages[index - 1].id : message.id
      let (parts, turn) = turn(
        of: message, key: key, isRunning: isBusy && index == messages.count - 1,
        splitting: splitting, visibleTools: visibleTools, work: work)
      guard parts.contains(where: { if case .stepStart = $0 { false } else { true } }) else { continue }
      var plain = message
      plain.parts = parts
      shown.append(plain)
      turns[message.id] = turn
    }
    if messages.last?.role != .assistant, isBusy || !messages.isEmpty {
      let waiting = work(nil), key = key(of: messages)
      if isBusy {
        let lines = shownLines(of: waiting)
        turns[rowID] = TurnWork(
          key: key, style: waiting.style, isWaiting: waiting.isWaiting, stretches: [0: lines], going: 0,
          entries: waiting.style == .oneLine ? lines.filter { !$0.isPassing }.map(Entry.line) : [], isRunning: true)
      } else if waiting.isStopped {
        turns[rowID] = TurnWork(key: key, style: waiting.style, showsHeader: true, isStopped: true, started: waiting.started, ended: waiting.ended)
      }
      if turns[rowID] != nil { shown.append(ChatMessage(id: rowID, role: .assistant, parts: [part(0)])) }
    }
    return (shown, turns)
  }

  /// The message that asked for the latest turn.
  static func key(of messages: [ChatMessage]) -> String {
    (messages.last?.role == .assistant ? messages.dropLast().last ?? messages.last : messages.last)?.id ?? rowID
  }

  /// A passing line gives its place to the one after it.
  private static func shownLines(of work: ConversationWork) -> [ConversationWork.Line] {
    work.lines.enumerated().filter { !$1.isPassing || $0 == work.lines.count - 1 }.map(\.element)
  }

  private static func turn(
    of message: ChatMessage, key: String, isRunning: Bool, splitting: Set<String>, visibleTools: Set<String>,
    work: (_ reply: ChatMessage?) -> ConversationWork
  ) -> (parts: [ChatMessagePart], turn: TurnWork) {
    let whole = work(message)
    let compact = whole.style == .oneLine
    // The first place is the header's, whether or not there is one.
    var parts: [ChatMessagePart] = [.stepStart]
    var stretches: [(place: Int, work: [ChatMessagePart])] = [(0, [])]
    var words: [(place: Int, stretch: Int, text: String)] = []
    var isSplit = false, isAnswering = false
    func stretch() {
      guard isSplit else { return }
      isSplit = false
      stretches.append((parts.count, []))
      parts.append(.stepStart)
    }
    for part in message.parts {
      switch part {
      case .stepStart:
        continue
      case .text(let text):
        isAnswering = text.text.allSatisfy(\.isWhitespace) == false
        guard isAnswering else { continue }
        words.append((parts.count, stretches.count - 1, text.text))
        parts.append(part)
        isSplit = true
      case .tool(let tool) where compact && visibleTools.contains(tool.toolName):
        parts.append(part)
      case _ where isWork(part):
        isAnswering = false
        stretch()
        stretches[stretches.count - 1].work.append(part)
      case .data(let data) where splitting.contains(data.type):
        isAnswering = false
        parts.append(part)
        isSplit = true
      case .data:
        parts.append(part)
      default:
        isAnswering = false
        parts.append(part)
      }
    }
    let isWorking = isRunning && !isAnswering
    if isWorking { stretch() }

    func said(in parts: [ChatMessagePart]) -> ConversationWork {
      var stretch = message
      stretch.parts = parts
      return work(stretch)
    }
    var turn = TurnWork(
      key: key, messageID: message.id, style: whole.style, title: whole.title, isWaiting: whole.isWaiting,
      isRunning: isRunning, isStopped: whole.isStopped && !isRunning, parts: message.parts, started: whole.started, ended: whole.ended)
    // A finished stretch may have done nothing but think.
    for (index, stretch) in stretches.enumerated() where !stretch.work.isEmpty || (isWorking && index == stretches.count - 1) {
      turn.stretches[stretch.place] = shownLines(of: said(in: stretch.work))
    }
    if isWorking { turn.going = stretches.last?.place }

    let isKept = { (place: Int) in turn.stretches[place]?.contains { !$0.isPassing } == true }
    // The last words, and all that came with them, are the reply. What was said before more work goes in with it.
    let reply = words.last?.stretch
    if !isWorking { turn.replyPlace = words.first { $0.stretch == reply }?.place }
    if stretches.contains(where: { isKept($0.place) && (compact || $0.place != turn.going) }) {
      for (index, stretch) in stretches.enumerated() where compact || stretch.place != turn.going {
        turn.entries += (turn.stretches[stretch.place] ?? []).filter { !$0.isPassing }.map(Entry.line)
        for said in words where said.stretch == index && said.stretch != reply {
          turn.entries.append(.words(said.text))
          turn.folded.insert(said.place)
        }
      }
    }
    turn.showsHeader = turn.entries.isEmpty == false || turn.isStopped
    turn.hasMore = parts.dropFirst().contains { if case .stepStart = $0 { false } else { true } }

    if isRunning || turn.showsHeader { parts[0] = part(0) }
    for stretch in stretches.dropFirst() where isRunning && !compact { parts[stretch.place] = part(stretch.place) }
    // Folded words close while the turn runs; after it there is nothing left of them to draw.
    if !isRunning { for place in turn.folded { parts[place] = .stepStart } }
    return (parts, turn)
  }

  private static func isWork(_ part: ChatMessagePart) -> Bool {
    switch part {
    case .tool(let tool): ToolWorkPresentation.isAwaitingApproval(tool.state) == false
    case .reasoning: true
    default: false
    }
  }

  /// How long it took, or has so far.
  /// - Parameter measured: What was measured of it here, for as long as the app has no time of its own for it.
  @MainActor func duration(at now: Date, measured: TimeInterval? = nil) -> TimeInterval? {
    if isRunning { return TurnWorkTimes.start(of: key).map(now.timeIntervalSince) }
    if let started, let ended { return ended.timeIntervalSince(started) }
    return measured ?? TurnWorkTimes.duration(of: key)
  }
}

/// How long the turns of this run of the app took, by the message that asked. The same message asked again is timed from
/// its new start.
@MainActor enum TurnWorkTimes {
  private static var starts: [String: Date] = [:]
  private static var durations: [String: TimeInterval] = [:]

  static func start(of key: String) -> Date? { starts[key] }
  static func duration(of key: String) -> TimeInterval? { durations[key] }

  /// The turn runs. The reply that takes the place of its waiting row goes on with its time.
  static func begin(_ key: String, at date: Date) {
    guard starts[key] == nil else { return }
    starts[key] = date
    durations[key] = nil
  }

  /// The turn ended.
  /// - Parameter wasSeen: Whether the conversation was there for it. Otherwise nobody knows when it ended.
  static func end(_ key: String, at date: Date, wasSeen: Bool = true) {
    guard let start = starts.removeValue(forKey: key), wasSeen else { return }
    durations[key] = date.timeIntervalSince(start)
  }
}

/// A turn that runs or has ended.
private struct TurnRun: Equatable {
  let key: String
  let isRunning: Bool
}

/// Times the latest turn also when it ends with no row to show for it.
struct TurnTiming: ViewModifier {
  let key: String?
  let isRunning: Bool

  func body(content: Content) -> some View {
    content.onChange(of: isRunning, initial: true) { was, isRunning in
      if let key, !isRunning { TurnWorkTimes.end(key, at: Date(), wasSeen: was) }
    }
  }
}

enum TurnWorkMotion {
  static let move = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.42)
  static let fade = Animation.easeOut(duration: 0.26)
  static let gap: CGFloat = 14
}

/// Room of a height, or around what is in it, that what comes after it moves along with as it changes.
struct TurnWorkRoom: Layout {
  /// The height of what is in it unless given.
  var height: CGFloat?
  var top: CGFloat = 0
  var bottom: CGFloat = 0
  /// How much of all that is open.
  var share: CGFloat = 1

  var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
    get { .init(.init(height ?? 0, share), .init(top, bottom)) }
    set {
      if height != nil { height = newValue.first.first }
      share = newValue.first.second
      (top, bottom) = (newValue.second.first, newValue.second.second)
    }
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let content = subviews.first else { return .zero }
    let ideal = content.sizeThatFits(.init(width: proposal.width, height: nil))
    return CGSize(width: proposal.width ?? ideal.width, height: (top + (height ?? ideal.height) + bottom) * share)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(
      at: CGPoint(x: bounds.minX, y: bounds.minY + top), anchor: .topLeading,
      proposal: .init(width: bounds.width, height: height))
  }
}

/// The room of a part of a reply and above it. In a reply that shows its work as lines, words open their room as the lines
/// before them close, and close it when more work and more words come after them.
struct PartSpacing: ViewModifier {
  let top: CGFloat
  let turn: TurnWork?
  let isWords: Bool
  let isFolded: Bool

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hasCome: Bool

  init(_ part: AssistantGroupedPart, top: CGFloat, turn: TurnWork?) {
    self.top = top
    self.turn = turn
    isWords = if case .text = part.kind { true } else { false }
    isFolded = turn?.isFolded(part) == true
    _hasCome = State(initialValue: turn?.isRunning != true)
  }

  func body(content: Content) -> some View {
    if turn == nil {
      content.padding(.top, top)
    } else {
      let isOpen = !isWords || (hasCome && !isFolded)
      TurnWorkRoom(top: top, share: isOpen ? 1 : 0) {
        content.opacity(isFolded ? 0 : 1).animation(.easeOut(duration: 0.16), value: isFolded)
      }
      .animation(reduceMotion ? nil : TurnWorkMotion.move, value: isOpen)
      .accessibilityHidden(isFolded)
      .allowsHitTesting(isFolded == false)
      .onAppear { hasCome = true }
    }
  }
}

/// The first stretch of a turn's work, and the header it folds into.
struct TurnWorkView: View {
  let turn: TurnWork
  let words: (String) -> AnyView

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var measured: TimeInterval?

  private var isShown: Bool { turn.going == 0 || turn.showsHeader || turn.currentLine != nil && turn.style == .oneLine }

  var body: some View {
    TurnWorkRoom(bottom: isShown && turn.hasMore ? TurnWorkMotion.gap : 0) {
      if turn.style == .oneLine {
        if isShown { compactWork }
      } else {
        work
      }
    }
      .animation(reduceMotion ? nil : TurnWorkMotion.move, value: isShown)
      .animation(reduceMotion ? nil : TurnWorkMotion.move, value: turn.showsHeader)
      .onChange(of: TurnRun(key: turn.key, isRunning: turn.isRunning), initial: true) { was, run in
        if run.isRunning {
          TurnWorkTimes.begin(run.key, at: turn.started ?? Date())
        } else {
          TurnWorkTimes.end(run.key, at: Date(), wasSeen: was.isRunning && was.key == run.key)
        }
        measured = TurnWorkTimes.duration(of: run.key)
      }
  }

  @ViewBuilder private var compactWork: some View {
    if turn.entries.isEmpty {
      compactLabel.frame(maxWidth: .infinity, alignment: .leading)
    } else {
      TurnWorkFoldView(isPlain: true) {
        compactLabel
      } content: {
        WorkList(turn: turn, words: words)
      }
    }
  }

  private var compactLabel: some View {
    HStack(spacing: 8) {
      if let context = turn.headerPreview {
        WorkPreview(context: context)
      }
      if let current = turn.currentLine {
        Text(current.text).lineLimit(1).monospacedDigit().accessibilityAddTraits(.updatesFrequently)
        if !turn.isWaiting { CircularLoader(size: 13) }
      } else if turn.showsHeader {
        if let title = turn.title, !turn.isStopped {
          Text(title).foregroundStyle(.secondary).lineLimit(1)
        } else {
          TimelineView(.periodic(from: .now, by: 1)) { timeline in
            Text(ToolWorkPresentation.turnWorkLabel(
              duration: turn.duration(at: timeline.date, measured: measured), isStopped: turn.isStopped))
              .monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
          }
        }
      }
    }
    .font(.body)
  }

  private var work: some View {
    ZStack(alignment: .topLeading) {
      WorkLines(lines: turn.stretches[0] ?? [], isGoing: turn.going == 0, givesWayToHeader: turn.showsHeader) { turn.duration(at: $0) }
      VerticalRevealLayout(progress: turn.showsHeader ? 1 : 0) {
        header.opacity(turn.showsHeader ? 1 : 0)
          .animation(.easeOut(duration: reduceMotion ? 0.2 : 0.28).delay(reduceMotion ? 0 : 0.1), value: turn.showsHeader)
      }
      .allowsHitTesting(turn.showsHeader)
      .accessibilityHidden(turn.showsHeader == false)
    }
  }

  private var header: some View {
    // The seconds run on until the reply is finished.
    TimelineView(.animation(minimumInterval: 0.25, paused: turn.isRunning == false)) { timeline in
      let label = ToolWorkPresentation.turnWorkLabel(duration: turn.duration(at: timeline.date, measured: measured), isStopped: turn.isStopped)
      if turn.entries.isEmpty {
        Text(label).font(.body).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
      } else {
        TurnWorkFoldView(label: label, isPlain: true) { WorkList(turn: turn, words: words) }
      }
    }
  }
}

/// A later stretch of a turn's work, below what the turn had said by then.
struct LaterTurnWorkView: View {
  let turn: TurnWork
  let place: Int

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let isGoing = turn.going == place
    TurnWorkRoom(top: isGoing ? TurnWorkMotion.gap : 0) {
      WorkLines(lines: turn.stretches[place] ?? [], isGoing: isGoing) { turn.duration(at: $0) }
    }
      .animation(reduceMotion ? nil : TurnWorkMotion.move, value: isGoing)
  }
}

/// What a stretch does, each line under the last. From the fifth on they move up a place, and the top one is faint.
private struct WorkLines: View {
  let lines: [ConversationWork.Line]
  let isGoing: Bool
  /// The header stands where they were, so they keep the room of one line for it.
  var givesWayToHeader = false
  /// How long the turn has taken by then.
  let taken: (Date) -> TimeInterval?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22
  @State private var isDrawn: Bool
  @State private var hasAppeared = false

  init(lines: [ConversationWork.Line], isGoing: Bool, givesWayToHeader: Bool = false, taken: @escaping (Date) -> TimeInterval?) {
    self.lines = lines
    self.isGoing = isGoing
    self.givesWayToHeader = givesWayToHeader
    self.taken = taken
    _isDrawn = State(initialValue: isGoing)
  }

  private var pitch: CGFloat { lineHeight + 8 }
  private var first: Int { max(0, lines.count - TurnWork.shownLines) }
  private var height: CGFloat {
    guard isGoing else { return givesWayToHeader ? lineHeight : 0 }
    return lines.isEmpty ? 0 : CGFloat(min(lines.count, TurnWork.shownLines)) * pitch - 8
  }

  var body: some View {
    TurnWorkRoom(height: height) {
      ZStack(alignment: .topLeading) {
        if isDrawn {
          // The one that has just left the top still fades.
          ForEach(Array(lines.enumerated().suffix(TurnWork.shownLines + 1)), id: \.offset) { index, line in
            WorkLine(line: line, isCurrent: isGoing && index == lines.count - 1, taken: taken)
              .frame(height: lineHeight)
              .modifier(Entrance(isAnimated: hasAppeared, from: reduceMotion ? 0 : first > 0 ? pitch : 10))
              // Words that come while the line moves move with it.
              .geometryGroup()
              .opacity(opacity(of: index))
              .animation(isGoing || reduceMotion ? TurnWorkMotion.fade : .easeOut(duration: 0.16), value: opacity(of: index))
              .offset(y: place(of: index))
              .animation(reduceMotion ? nil : TurnWorkMotion.move, value: place(of: index))
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .clipShape(Rectangle().inset(by: -2))
    }
    .animation(reduceMotion ? nil : TurnWorkMotion.move, value: height)
    .onAppear { hasAppeared = true }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(lines.last?.text ?? "")
    .accessibilityAddTraits(.updatesFrequently)
    .accessibilityHidden(isGoing == false)
    .allowsHitTesting(false)
    .onChange(of: isGoing) { _, isGoing in if isGoing { isDrawn = true } }
    .task(id: isGoing) {
      guard isGoing == false, isDrawn else { return }
      try? await Task.sleep(for: .milliseconds(500))
      if Task.isCancelled == false { isDrawn = false }
    }
  }

  private func opacity(of index: Int) -> Double {
    guard isGoing, index >= first else { return 0 }
    return index == first && first > 0 ? 0.42 : 1
  }

  /// Folding, they gather where the header comes.
  private func place(of index: Int) -> CGFloat {
    if isGoing { return CGFloat(index - first) * pitch }
    return reduceMotion ? CGFloat(index - first) * pitch : CGFloat(max(0, index - first)) * 9
  }
}

/// How a new line comes in, below the ones that were there before it.
private struct Entrance: ViewModifier {
  let from: CGFloat
  @State private var isIn: Bool

  init(isAnimated: Bool, from: CGFloat) {
    self.from = from
    _isIn = State(initialValue: isAnimated == false)
  }

  func body(content: Content) -> some View {
    content
      .opacity(isIn ? 1 : 0)
      .animation(TurnWorkMotion.fade, value: isIn)
      .offset(y: isIn ? 0 : from)
      .animation(TurnWorkMotion.move, value: isIn)
      .onAppear { isIn = true }
  }
}

private struct WorkLine: View {
  let line: ConversationWork.Line
  let isCurrent: Bool
  let taken: (Date) -> TimeInterval?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var text: String { isCurrent ? line.text : line.finished ?? line.text }
  /// Counting changes the number in place; anything else changes the line.
  private var words: String { text.filter { !$0.isNumber } }

  var body: some View {
    HStack(spacing: 9) {
      ZStack(alignment: .leading) {
        Text(text)
          .monospacedDigit()
          .lineLimit(1)
          .contentTransition(reduceMotion ? .opacity : .numericText())
          .id(words)
          .transition(.opacity)
      }
      if isCurrent {
        CircularLoader(size: 13).transition(.opacity)
        WorkMinutes(taken: taken).transition(.opacity)
      }
    }
    .font(.body)
    .foregroundStyle(isCurrent ? .primary : .secondary)
    .animation(TurnWorkMotion.fade, value: text)
    .animation(TurnWorkMotion.fade, value: isCurrent)
  }
}

/// How long a turn has taken so far, once that is a minute: "2 min".
struct WorkMinutes: View {
  let taken: (Date) -> TimeInterval?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  static func label(_ taken: TimeInterval) -> String? {
    guard taken >= 60 else { return nil }
    return Duration.seconds(taken).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, fractionalPart: .hide(rounded: .down)))
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { timeline in
      let label = taken(timeline.date).flatMap(Self.label)
      ZStack {
        if let label {
          Text(label).monospacedDigit().lineLimit(1).fixedSize()
            .contentTransition(reduceMotion ? .opacity : .numericText())
            .transition(.opacity)
        }
      }
      .foregroundStyle(.secondary)
      .animation(TurnWorkMotion.fade, value: label)
    }
  }
}

private struct WorkPreview: View {
  let context: ConversationWork.PreviewContext
  @Environment(\.workLinePreview) private var preview

  private enum Source: Hashable {
    case header(String?)
    case step(String?, calls: [String], items: [String])
  }

  private var source: Source {
    // The host animates changes within a header's pile; only the expanded steps change identity with their sources.
    context.isExpanded
      ? .step(context.messageID, calls: context.line.calls, items: context.line.itemIDs)
      : .header(context.messageID)
  }

  var body: some View {
    if let preview {
      preview.render(context)
        .fixedSize()
        .id(source)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
  }
}

/// What the header opens to: all of the lines, and what was said between them.
private struct WorkList: View {
  let turn: TurnWork
  let words: (String) -> AnyView

  @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(turn.entries.enumerated()), id: \.offset) { index, entry in
        switch entry {
        case .line(let line):
          let current = index == turn.entries.count - 1 && turn.currentLine?.isPassing == false && turn.style == .oneLine
          HStack(spacing: 8) {
            if turn.style == .oneLine {
              WorkPreview(context: .init(messageID: turn.messageID, line: line, lines: [line], isCurrent: current, isExpanded: true))
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              Text(current ? line.text : line.finished ?? line.text).frame(maxWidth: .infinity, alignment: .leading)
              if let note = line.note { Text(note) }
            }
          }
          .font(.body)
          .foregroundStyle(.secondary)
          .frame(minHeight: lineHeight)
          .accessibilityElement(children: .combine)
        case .words(let text):
          words(text)
        }
      }
    }
  }
}

/// A turning arc, for something that takes a moment.
struct CircularLoader: View {
  var size: CGFloat = 16
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(paused: reduceMotion)) { timeline in
      let turn = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8
      ZStack {
        Circle().strokeBorder(.primary.opacity(0.13), lineWidth: 1.8)
        Circle()
          .inset(by: 0.9)
          .trim(from: 0, to: 0.25)
          .stroke(.primary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
          .rotationEffect(.degrees(turn * 360))
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}
