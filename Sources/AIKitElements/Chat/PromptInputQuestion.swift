import Foundation
import SwiftUI

/// One question the agent puts to the user, answered from the composer.
public struct AskUserQuestion: Identifiable, Hashable, Sendable {
  public struct Option: Hashable, Sendable {
    /// What an answer names the option by. Its label, unless two can have the same.
    public var id: String {
      get { givenID ?? label }
      set { givenID = newValue }
    }
    private var givenID: String?
    public var label: String
    public var description: String?
    /// Shown under the option in a monospaced block, such as a code sample or a layout sketch.
    public var preview: String?
    /// A picture of the answer, shown before its words. When every option has one, they are large, side by side and with
    /// their words under them, and holding one shows all of it on iPhone and iPad.
    public var picture: URL?
    /// A few characters in the corner of a large picture, such as how long a clip is.
    public var pictureBadge: String?
    /// What VoiceOver says the picture is, such as "clip, 12 seconds".
    public var pictureLabel: String?
    /// Where the picture is from, which opens from the large one.
    public var link: URL?

    public init(
      _ label: String,
      id: String? = nil,
      description: String? = nil,
      preview: String? = nil,
      picture: URL? = nil,
      pictureBadge: String? = nil,
      pictureLabel: String? = nil,
      link: URL? = nil
    ) {
      givenID = id
      self.label = label
      self.description = description
      self.preview = preview
      self.picture = picture
      self.pictureBadge = pictureBadge
      self.pictureLabel = pictureLabel
      self.link = link
    }
  }

  public enum Answer: Hashable, Sendable {
    /// The options picked, by id, which is the label of one that wasn't given any, in the order they were picked. Empty
    /// when a multi-select question is left with nothing checked.
    case options([String])
    /// What the user typed instead of picking an option.
    case text(String)
  }

  public var id: String
  /// A short label for the question, shown above it.
  public var header: String
  public var question: String
  public var options: [Option]
  public var multiSelect: Bool
  /// Whether the composer's text field can answer instead of the options.
  public var allowsCustomAnswer: Bool
  /// What the empty text field says while it can answer, instead of "Type your own answer".
  public var customAnswerPlaceholder: String?

  public init(
    id: String,
    header: String,
    question: String,
    options: [Option],
    multiSelect: Bool = false,
    allowsCustomAnswer: Bool = true,
    customAnswerPlaceholder: String? = nil
  ) {
    self.id = id
    self.header = header
    self.question = question
    self.options = options
    self.multiSelect = multiSelect
    self.allowsCustomAnswer = allowsCustomAnswer
    self.customAnswerPlaceholder = customAnswerPlaceholder
  }
}

/// The questions the agent is waiting on, answered together.
public struct AskUserQuestionRequest: Identifiable, Hashable, Sendable {
  public var id: String
  public var questions: [AskUserQuestion]

  public init(id: String, questions: [AskUserQuestion]) {
    self.id = id
    self.questions = questions
  }
}

/// Keep this value above a transient composer to restore partial answers when it reopens.
/// Each prompt input draft and question request has its own session.
public struct PromptInputQuestionDrafts {
  struct Key: Hashable {
    let draftID: AnyHashable?
    let requestID: String
  }

  private var sessions: [Key: PromptInputQuestionSession] = [:]

  public init() {}

  subscript(key: Key) -> PromptInputQuestionSession {
    get { sessions[key] ?? PromptInputQuestionSession(requestID: key.requestID) }
    set { sessions[key] = newValue }
  }

  mutating func remove(_ key: Key) { sessions[key] = nil }
}

/// Where VoiceOver goes as a question comes and goes.
enum PromptInputVoiceOverTarget: Hashable {
  /// One question of a request.
  case question(PromptInputQuestionDrafts.Key, String)
  case field

  /// - Parameters:
  ///   - closed: The question that was on screen.
  ///   - shown: The one there is now.
  ///   - draftID: The draft in the composer now. A question that left with its draft wasn't closed, and moves nothing.
  static func after(_ closed: Self?, shown: Self?, draftID: AnyHashable?) -> Self? {
    if let shown { return shown }
    guard case .question(let key, _) = closed, key.draftID == draftID else { return nil }
    return .field
  }
}

public enum PromptInputQuestionShortcuts: Sendable {
  /// While the question has focus on macOS, 1–9 pick an option and Return advances.
  case numbers
}

public extension View {
  func promptInputQuestionShortcuts(_ shortcuts: PromptInputQuestionShortcuts?) -> some View {
    environment(\.promptInputQuestionShortcuts, shortcuts)
  }

  /// Turns the composer into the answer sheet for `request` while it's non-nil: the question and
  /// its options open above the text field, the text field takes a typed answer, and send becomes
  /// Next, then Submit. `onSubmit` gets every answer keyed by question id. With `onDismiss`, the
  /// request can be closed without answering.
  ///
  /// With `drafts`, partial answers outlive the composer, and VoiceOver moves to the question as it
  /// opens and to the text field as it closes. The question is a heading to it. The keyboard focus
  /// stays where it is.
  func promptInputQuestion(
    _ request: AskUserQuestionRequest?,
    drafts: Binding<PromptInputQuestionDrafts>? = nil,
    onSubmit: @escaping ([String: AskUserQuestion.Answer]) -> Void,
    onDismiss: (() -> Void)? = nil
  ) -> some View {
    environment(
      \.promptInputQuestion,
      PromptInputQuestionStore(request: request, drafts: drafts, onSubmit: onSubmit, onDismiss: onDismiss)
    )
  }
}

struct PromptInputQuestionStore: @unchecked Sendable {
  var request: AskUserQuestionRequest?
  var drafts: Binding<PromptInputQuestionDrafts>?
  var onSubmit: ([String: AskUserQuestion.Answer]) -> Void = { _ in }
  var onDismiss: (() -> Void)?

  /// The request, when it has a question to show.
  var activeRequest: AskUserQuestionRequest? {
    guard let request, request.questions.isEmpty == false else { return nil }
    return request
  }
}

private struct PromptInputQuestionKey: EnvironmentKey {
  static let defaultValue = PromptInputQuestionStore()
}

extension EnvironmentValues {
  @Entry var promptInputQuestionShortcuts: PromptInputQuestionShortcuts? = nil

  var promptInputQuestion: PromptInputQuestionStore {
    get { self[PromptInputQuestionKey.self] }
    set { self[PromptInputQuestionKey.self] = newValue }
  }
}

// MARK: - Answering

/// Where the user is in a request and what they've answered so far.
struct PromptInputQuestionSession: Equatable {
  struct Draft: Equatable {
    var selectedIDs: [String] = []
    var customAnswer: String = ""
  }

  var requestID: String?
  var index: Int = 0
  var drafts: [String: Draft] = [:]
  var movesForward = true
  var isCollapsed = false

  init(requestID: String? = nil) {
    self.requestID = requestID
  }

  func draft(for question: AskUserQuestion) -> Draft {
    drafts[question.id] ?? Draft()
  }

  /// A typed answer stands in for the options, so none of them show as picked while there is one.
  func isSelected(_ id: String, in question: AskUserQuestion) -> Bool {
    let draft = draft(for: question)
    if question.allowsCustomAnswer, draft.customAnswer.isBlank == false { return false }
    return draft.selectedIDs.contains(id)
  }

  /// The answer to send for one question, or nil while it still needs one. Checking nothing on a
  /// multi-select question answers "none of these".
  static func answer(for question: AskUserQuestion, draft: Draft?) -> AskUserQuestion.Answer? {
    if question.allowsCustomAnswer, let custom = draft?.customAnswer.trimmed, custom.isEmpty == false {
      return .text(custom)
    }
    let offered = Set(question.options.map(\.id))
    let selected = (draft?.selectedIDs ?? []).filter(offered.contains)
    if question.multiSelect { return .options(selected) }
    return selected.first.map { .options([$0]) }
  }

  /// Every answer keyed by question id, or nil while any question still needs one.
  func answers(for questions: [AskUserQuestion]) -> [String: AskUserQuestion.Answer]? {
    var result: [String: AskUserQuestion.Answer] = [:]
    for question in questions {
      guard let answer = Self.answer(for: question, draft: drafts[question.id]) else { return nil }
      result[question.id] = answer
    }
    return result
  }

  /// Picks or unpicks an option. Picking clears the typed answer; whatever was typed is returned
  /// so it can be kept somewhere instead of lost.
  mutating func toggle(_ id: String, in question: AskUserQuestion) -> String? {
    var draft = draft(for: question)
    let displaced = question.allowsCustomAnswer ? draft.customAnswer.trimmed : ""
    draft.customAnswer = ""
    if question.multiSelect {
      if let existing = draft.selectedIDs.firstIndex(of: id) {
        draft.selectedIDs.remove(at: existing)
      } else {
        draft.selectedIDs.append(id)
      }
    } else {
      draft.selectedIDs = [id]
    }
    drafts[question.id] = draft
    return displaced.isEmpty ? nil : displaced
  }

  /// Typing an answer drops the options picked.
  mutating func setCustomAnswer(_ text: String, for question: AskUserQuestion) {
    guard question.allowsCustomAnswer else { return }
    var draft = draft(for: question)
    draft.customAnswer = text
    if text.isBlank == false { draft.selectedIDs = [] }
    drafts[question.id] = draft
  }
}

private extension String {
  var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
  var isBlank: Bool { trimmed.isEmpty }
}

// MARK: - Panel

/// The question, its options and the request's controls, drawn inside the composer above the text.
struct PromptInputQuestionPanel: View {
  let request: AskUserQuestionRequest
  let session: PromptInputQuestionSession
  let onSelect: (AskUserQuestion, String) -> Void
  let onToggleCollapsed: () -> Void
  let onDismiss: (() -> Void)?
  let onAdvance: () -> Void
  let voiceOver: AccessibilityFocusState<PromptInputVoiceOverTarget?>.Binding
  let key: PromptInputQuestionDrafts.Key

  #if os(macOS)
  @Environment(\.promptInputQuestionShortcuts) private var shortcuts
  #endif

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.promptInputQuestion) private var questionStore
  @Namespace private var selectionNamespace
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var bodyHeight: CGFloat = 0
  /// The questions none of whose pictures could be shown, as they were asked: asked again, or with other pictures, they are tried again.
  @State private var withoutPictures: Set<AskUserQuestionRequest> = []

  /// Past this the question and its options scroll inside the composer.
  private let maxBodyHeight: CGFloat = 340
  private let optionInset: CGFloat = 10

  private var question: AskUserQuestion {
    request.questions[min(session.index, request.questions.count - 1)]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if isPlain { plainHeader } else { headerRow }
      if session.isCollapsed == false {
        ScrollView {
          // A container, so the question leaving and the one arriving can transition together.
          ZStack(alignment: .topLeading) {
            questionBody
              .id(question.id)
              .transition(questionTransition)
          }
          // Measured heights land outside the change that caused them, so they animate themselves:
          // the composer grows open on arrival and eases between questions of different heights.
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { bodyHeight = height }
          }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(bodyHeight > maxBodyHeight ? .automatic : .hidden)
        .frame(height: min(bodyHeight, maxBodyHeight))
        // Out to the composer's edges, which a row of pictures scrolls to.
        .padding(.horizontal, -textInset)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .blurred))
      }
    }
    .padding(.bottom, session.isCollapsed ? 0 : 4)
    #if os(macOS)
    // Only this subtree, never the neighboring text editor or another window.
    .focusable(shortcuts == .numbers && !session.isCollapsed)
    .onKeyPress(phases: .down) { press in
      guard shortcuts == .numbers, !session.isCollapsed, press.modifiers.isEmpty else { return .ignored }
      if press.key == .return {
        onAdvance()
        return .handled
      }
      guard let number = Int(press.characters), (1...9).contains(number), number <= question.options.count else { return .ignored }
      onSelect(question, question.options[number - 1].id)
      return .handled
    }
    #endif
  }

  /// The next question drifts in from the side it's on as the last one drifts out the other way.
  /// With Reduce Motion on, questions crossfade in place.
  private var questionTransition: AnyTransition {
    if reduceMotion {
      return .asymmetric(insertion: .opacity, removal: .opacity.combined(with: .yieldsHeight))
    }
    let drift: CGFloat = session.movesForward ? 40 : -40
    return .asymmetric(
      insertion: .offset(x: drift).combined(with: .opacity).combined(with: .blurred),
      removal: .offset(x: -drift).combined(with: .opacity).combined(with: .blurred).combined(with: .yieldsHeight)
    )
  }

  private var textInset: CGFloat { chatTheme.composer.metrics.textInset }

  /// A heading, for a host that keeps its drafts.
  private var questionTraits: AccessibilityTraits { questionStore.drafts == nil ? [] : .isHeader }

  private var asked: AskUserQuestionRequest { AskUserQuestionRequest(id: request.id, questions: [question]) }

  private var isPlain: Bool { chatTheme.composer.questionStyle == .plain }

  // MARK: Header

  /// The question itself, which the way out sits beside.
  private var plainHeader: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(LocalizedStringKey(question.question))
        .font(.headline)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityFocused(voiceOver, equals: .question(key, question.id))
        .accessibilityAddTraits(questionTraits)
      if let onDismiss {
        Button(action: onDismiss) {
          Image(systemName: "xmark")
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss question without answering")
      }
    }
  }

  private var headerRow: some View {
    HStack(spacing: 4) {
      Button(action: onToggleCollapsed) {
        HStack(spacing: 6) {
          Text(question.header)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .layoutPriority(1)
          if session.isCollapsed {
            Text(question.question)
              .font(.footnote)
              .foregroundStyle(.tertiary)
              .lineLimit(1)
              .transition(.opacity)
          }
          Spacer(minLength: 8)
          if request.questions.count > 1 {
            Text("\(session.index + 1) of \(request.questions.count)")
              .font(.footnote)
              .monospacedDigit()
              .foregroundStyle(.tertiary)
              .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(session.index)))
          }
          Image(systemName: "chevron.down")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(session.isCollapsed ? 180 : 0))
            .frame(width: 24, height: 24)
        }
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(session.isCollapsed ? "Show question" : "Hide question")
      .accessibilityValue(question.header)

      if let onDismiss {
        Button(action: onDismiss) {
          Image(systemName: "xmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 24, height: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss question without answering")
      }
    }
    .frame(minHeight: 24)
  }

  // MARK: Question

  private var questionBody: some View {
    VStack(alignment: .leading, spacing: 10) {
      if isPlain == false {
        Text(LocalizedStringKey(question.question))
          .font(.body)
          .foregroundStyle(.primary)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityFocused(voiceOver, equals: .question(key, question.id))
          .accessibilityAddTraits(questionTraits)
          .padding(.horizontal, textInset)
      }

      // Large words have more room in the list, beside a small picture.
      if question.isAnsweredWithPictures, dynamicTypeSize.isAccessibilitySize == false, withoutPictures.contains(asked) == false {
        PromptInputQuestionPictures(
          question: question,
          picked: session.draft(for: question).selectedIDs,
          inset: textInset,
          onSelect: { onSelect(question, $0.id) },
          onNoPictures: { [asked] in withoutPictures.insert(asked) }
        )
        // Another picture or name for an answer starts over, so a tap never answers with one that isn't seen.
        .id(question.options)
      } else {
        VStack(spacing: 2) {
          ForEach(question.options, id: \.id) { option in
            optionRow(option)
          }
        }
        // Wider than the text column, so a picked option's highlight reaches past its indicator.
        .padding(.horizontal, textInset - optionInset)
      }
    }
  }

  private func optionRow(_ option: AskUserQuestion.Option) -> some View {
    let isSelected = session.isSelected(option.id, in: question)
    let picture = withoutPictures.contains(asked) ? nil : option.picture
    return Button {
      onSelect(question, option.id)
    } label: {
      HStack(alignment: picture == nil ? .firstTextBaseline : .center, spacing: picture == nil ? 10 : 12) {
        if isPlain == false || question.multiSelect {
          Image(systemName: indicatorSymbol(isSelected: isSelected))
            .font(.body)
            .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace.downUp))
            .frame(width: 20)
        }
        if let picture {
          AsyncImage(url: picture) { $0.resizable().scaledToFill() } placeholder: { Color.primary.opacity(0.06) }
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
        }

        VStack(alignment: .leading, spacing: 2) {
          Text(option.label)
            .font(isPlain ? .body : .callout.weight(.medium))
            .foregroundStyle(isPlain || isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.8)))
            .accessibilityLabel([option.label, picture == nil ? nil : option.pictureLabel].compactMap { $0 }.joined(separator: ", "))
          if let description = option.description, description != option.label {
            Text(description)
              .font(isPlain ? .subheadline : .footnote)
              .foregroundStyle(.secondary)
          }
          if let preview = option.preview {
            Text(preview)
              .font(.caption.monospaced())
              .foregroundStyle(.secondary)
              .padding(8)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 8))
              .padding(.top, 4)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.vertical, picture == nil ? 9 : 4)
      .padding(.horizontal, optionInset)
      .background {
        if isSelected {
          selectionHighlight(for: option)
        }
      }
      .contentShape(.rect(cornerRadius: 14))
    }
    .buttonStyle(PromptInputQuestionOptionStyle())
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  /// Single choice slides one highlight between options; multiple choice lights each one picked.
  /// With Reduce Motion on, the single-choice highlight fades between options instead of sliding.
  @ViewBuilder
  private func selectionHighlight(for option: AskUserQuestion.Option) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    if question.multiSelect || reduceMotion {
      shape.fill(Color.primary.opacity(0.06))
    } else {
      shape.fill(Color.primary.opacity(0.06))
        .matchedGeometryEffect(id: "selection-\(question.id)", in: selectionNamespace)
    }
  }

  private func indicatorSymbol(isSelected: Bool) -> String {
    if question.multiSelect {
      return isSelected ? "checkmark.square.fill" : "square"
    }
    return isSelected ? "checkmark.circle.fill" : "circle"
  }
}

private struct PromptInputQuestionOptionStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(Color.primary.opacity(configuration.isPressed ? 0.04 : 0))
      }
      .scaleEffect(configuration.isPressed ? 0.98 : 1)
      .animation(.snappy(duration: 0.18), value: configuration.isPressed)
  }
}

struct BlurModifier: ViewModifier {
  let radius: CGFloat

  func body(content: Content) -> some View {
    content.blur(radius: radius)
  }
}

/// Takes no height while leaving, so the container sizes to what's arriving straight away.
private struct YieldsHeightModifier: ViewModifier {
  let yields: Bool

  func body(content: Content) -> some View {
    content.frame(height: yields ? 0 : nil, alignment: .top)
  }
}

extension AnyTransition {
  static var blurred: AnyTransition {
    .modifier(active: BlurModifier(radius: 6), identity: BlurModifier(radius: 0))
  }

  fileprivate static var yieldsHeight: AnyTransition {
    .modifier(active: YieldsHeightModifier(yields: true), identity: YieldsHeightModifier(yields: false))
  }
}
