import AVFoundation
import AIKit
import SwiftUI

public extension View {
  /// Puts a microphone in the composer that dictates into it, transcribing with `model`.
  ///
  /// Tap the microphone to talk hands-free: the composer turns into one row of cancel, a live
  /// waveform, stop and send. Stop puts what was said into the field to edit; send sends it.
  /// Hold the microphone instead to talk while pressing: let go to send, or slide onto the left
  /// half and let go to cancel. What went wrong is said in the row, with a way to try again.
  ///
  /// The app needs `NSMicrophoneUsageDescription` in its Info.plist, and on macOS the audio input
  /// entitlement when sandboxed.
  /// - Parameter onEvent: Each step of a dictation, for the app's own log.
  func promptInputDictation(
    _ model: any TranscriptionModel, onEvent: @escaping @MainActor (PromptInputDictationEvent) -> Void = { _ in }
  ) -> some View {
    environment(\.promptInputDictationModel, model).environment(\.promptInputDictationEvents, onEvent)
  }

  /// Names the draft in the composer, for what is kept with it past the composer: a recording whose
  /// words didn't come is there again, with Try again, in the next composer of the same draft.
  func promptInputDraftID(_ id: (any Hashable & Sendable)?) -> some View {
    environment(\.promptInputDraftID, id.map { AnyHashable($0) })
  }

  /// Says above this view what letting go of the microphone does while it is held: "Release to send", or to cancel. For
  /// a host that draws its own surface around a `PromptInputField`; it goes outside of that surface.
  /// `StandardPromptInputStyle` has it already.
  func promptInputDictationPrompt() -> some View {
    modifier(PromptInputDictationPromptModifier())
  }
}

/// What happened to a dictation, for an app's own log. Never what was said.
public enum PromptInputDictationEvent: Sendable, Equatable {
  case started
  /// The microphone couldn't be used.
  case couldNotStart(String)
  /// Something else took the microphone or changed how the app uses sound.
  case disturbed(String)
  /// How long it recorded in seconds, for how long the person saw it record, and the loudest it got in decibels:
  /// about -50 is quiet speech, and -120 or less is a microphone that gave nothing. No bytes is a file that couldn't
  /// be read.
  case stopped(recorded: Double, seen: Double, loudest: Double, bytes: Int)
  /// The words came, so many letters, after so many seconds.
  case transcribed(letters: Int, after: Double)
  case failed(String)
  case cancelled
}

private struct PromptInputDictationModelKey: EnvironmentKey {
  static var defaultValue: (any TranscriptionModel)? { nil }
}

private struct PromptInputDictationEventsKey: EnvironmentKey {
  static var defaultValue: @MainActor (PromptInputDictationEvent) -> Void { { _ in } }
}

private struct PromptInputDraftIDKey: EnvironmentKey {
  static var defaultValue: AnyHashable? { nil }
}

extension EnvironmentValues {
  var promptInputDictationModel: (any TranscriptionModel)? {
    get { self[PromptInputDictationModelKey.self] }
    set { self[PromptInputDictationModelKey.self] = newValue }
  }

  var promptInputDictationEvents: @MainActor (PromptInputDictationEvent) -> Void {
    get { self[PromptInputDictationEventsKey.self] }
    set { self[PromptInputDictationEventsKey.self] = newValue }
  }

  var promptInputDraftID: AnyHashable? {
    get { self[PromptInputDraftIDKey.self] }
    set { self[PromptInputDraftIDKey.self] = newValue }
  }
}

/// Where a dictation's text goes once it's transcribed.
enum PromptInputDictationOutcome: Equatable {
  /// Into the field, after whatever is there.
  case insert
  /// Into the field, then sent.
  case send
}

/// The field a dictation was started in, where its text goes whatever has taken the composer since.
enum PromptInputDictationDestination: Equatable {
  case draft
  /// The typed answer to one question of a request.
  case question(id: String, requestID: String)

  init(question: AskUserQuestion?, in request: AskUserQuestionRequest?) {
    if let question, let request { self = .question(id: question.id, requestID: request.id) } else { self = .draft }
  }

  /// The question it was started in, while `request` still asks it.
  func question(in request: AskUserQuestionRequest?) -> AskUserQuestion? {
    guard case .question(let id, let requestID) = self, let request, request.id == requestID else { return nil }
    return request.questions.first { $0.id == id }
  }
}

/// The microphone, writing to a file. A test has one of its own.
@MainActor
protocol PromptInputRecorder: AnyObject {
  /// False too when something else stopped it.
  var isRecording: Bool { get }
  /// How long it has recorded, until it is stopped.
  var currentTime: TimeInterval { get }
  func decibels() -> Float
  func stop()
  /// The recording, once it is stopped. Its file stays until it is discarded.
  func read() throws -> Data
  func discard()
}

private final class PromptInputMicrophone: PromptInputRecorder {
  private let recorder: AVAudioRecorder

  init() throws {
    let url = FileManager.default.temporaryDirectory
      .appending(path: "aikit-dictation-\(UUID().uuidString).m4a")
    recorder = try AVAudioRecorder(url: url, settings: [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 16_000,
      AVNumberOfChannelsKey: 1,
      AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
    ])
    recorder.isMeteringEnabled = true
    guard recorder.record() else {
      recorder.deleteRecording()
      throw PromptInputDictationError.microphoneUnavailable
    }
  }

  var isRecording: Bool { recorder.isRecording }
  var currentTime: TimeInterval { recorder.currentTime }

  func decibels() -> Float {
    recorder.updateMeters()
    return recorder.averagePower(forChannel: 0)
  }

  func stop() { recorder.stop() }

  func read() throws -> Data { try Data(contentsOf: recorder.url) }

  func discard() {
    recorder.stop()
    recorder.deleteRecording()
  }
}

/// The app's sound, while somebody dictates. One dictation has it at a time.
@MainActor
private enum PromptInputSound {
  private static weak var owner: PromptInputDictation?
  #if os(iOS)
  /// What the app's sound was for before.
  private static var before: (category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions)?
  #endif

  /// Another dictation that still records ends with what it has.
  static func take(for dictation: PromptInputDictation) throws {
    if let owner, owner !== dictation { owner.finish(.insert) }
    #if os(iOS)
    let session = AVAudioSession.sharedInstance()
    if owner == nil { before = (session.category, session.mode, session.categoryOptions) }
    #endif
    owner = dictation
    try claim()
  }

  static func claim() throws {
    #if os(iOS)
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.record, mode: .default)
    try session.setActive(true)
    #endif
  }

  /// Other apps' audio resumes, and the app's own is for what it was. Failing at either changes nothing for the dictation.
  static func giveBack(from dictation: PromptInputDictation) {
    guard owner === dictation else { return }
    owner = nil
    #if os(iOS)
    let session = AVAudioSession.sharedInstance()
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
    if let before { try? session.setCategory(before.category, mode: before.mode, options: before.options) }
    before = nil
    #endif
  }
}

/// A dictation in the composer: the microphone recording, how loud it is, and its transcription.
/// The recording is kept until its words are in the field, or the person cancels it: with its draft when that has a name,
/// or else with its composer.
@MainActor
@Observable
final class PromptInputDictation {
  enum Failure: Equatable {
    /// There is no recording: the microphone couldn't be used.
    case notRecorded
    /// No words came, and it was quiet all along. The recording is kept, as the next one is.
    case heardNothing
    case notTranscribed

    var text: String {
      switch self {
      case .notRecorded: "Couldn’t use the microphone"
      case .heardNothing: "Didn’t hear anything"
      case .notTranscribed: "Couldn’t write that down"
      }
    }
  }

  enum Phase: Equatable {
    case idle
    case recording
    case transcribing(PromptInputDictationOutcome)
    case failed(Failure)
  }

  /// What a composer gives a dictation to work with, as the composer is now.
  struct Composer {
    let id: UUID
    let model: any TranscriptionModel
    var onEvent: @MainActor (PromptInputDictationEvent) -> Void = { _ in }
    /// Gets the words and where they were spoken for. It resets the dictation itself, so it can animate that with the
    /// words landing.
    let deliver: @MainActor (String, PromptInputDictationDestination, PromptInputDictationOutcome) -> Void
  }

  /// The dictations of the drafts that have a name.
  @ObservationIgnored private static var drafts: [AnyHashable: PromptInputDictation] = [:]

  static func of(draft: AnyHashable) -> PromptInputDictation {
    if let dictation = drafts[draft] { return dictation }
    let dictation = PromptInputDictation(draft: draft) { try PromptInputMicrophone() }
    drafts[draft] = dictation
    return dictation
  }

  private(set) var phase: Phase = .idle
  private(set) var destination = PromptInputDictationDestination.draft
  /// The finger that started the recording is still down past the hold delay: letting go sends.
  var isHolding = false
  /// Holding, the finger is over the composer's left half: letting go cancels.
  var cancelsOnRelease = false
  /// Bumped each time something goes wrong.
  private(set) var failures = 0
  /// The model is still fetching what it needs, such as its language.
  private(set) var isPreparing = false
  /// The recording's loudness, 0 to 1, oldest first; only as many as the waveform can show.
  private(set) var levels: [Double] = []
  /// When the newest level was read, so the waveform can scroll smoothly until the next.
  private(set) var newestLevelDate = Date()

  /// How often the loudness is read; the waveform moves one bar per reading.
  static let levelInterval: TimeInterval = 0.06
  private static let maxLevels = 200
  /// Quieter than this all along, nobody spoke into the microphone.
  static let silence: Double = -50
  /// Longer than this without words, transcribing has failed.
  @ObservationIgnored private let patience: Duration

  @ObservationIgnored private let draft: AnyHashable?
  /// The one the words go to: the last to come on screen of those that still are, or the last there was.
  @ObservationIgnored private var composer: Composer?
  /// Those on screen, in the order they came: one that is made anew is there twice for a moment.
  @ObservationIgnored private var composers: [Composer] = []
  @ObservationIgnored private let record: @MainActor () throws -> any PromptInputRecorder
  @ObservationIgnored private var recorder: (any PromptInputRecorder)?
  /// How long it had recorded when it was last seen to.
  @ObservationIgnored private var length: TimeInterval = 0
  /// The sound was taken back once from the rest of the app.
  @ObservationIgnored private var hasReclaimed = false
  /// Goes up as an attempt at transcribing ends, so what comes later of it is dropped.
  @ObservationIgnored private var attempt = 0
  @ObservationIgnored private var loudest = -160.0
  @ObservationIgnored private var started = Date()
  @ObservationIgnored private var meterTask: Task<Void, Never>?
  @ObservationIgnored private var transcriptionTask: Task<Void, Never>?
  @ObservationIgnored private var patienceTask: Task<Void, Never>?
  @ObservationIgnored private var preparation: Task<Void, Never>?
  @ObservationIgnored private var watching: [Task<Void, Never>] = []

  convenience init() { self.init { try PromptInputMicrophone() } }

  init(draft: AnyHashable? = nil, patience: Duration = .seconds(90), record: @escaping @MainActor () throws -> any PromptInputRecorder) {
    self.draft = draft
    self.patience = patience
    self.record = record
  }

  var isActive: Bool { phase != .idle }

  /// What the row says in the waveform's place.
  var message: String? {
    if case .failed(let failure) = phase { return failure.text }
    return isPreparing && isActive ? "Downloading your language" : nil
  }

  // MARK: The composer

  private func onEvent(_ event: PromptInputDictationEvent) { composer?.onEvent(event) }

  /// A composer is on screen, or something about it changed.
  func appeared(_ composer: Composer) {
    if let place = composers.firstIndex(where: { $0.id == composer.id }) { composers[place] = composer } else { composers.append(composer) }
    self.composer = composers.last
  }

  /// The composer went away. What was being said goes into its draft, unless another took its place.
  func disappeared(_ id: UUID) {
    composers.removeAll { $0.id == id }
    if let next = composers.last { composer = next }
    letGo()
    guard phase == .recording else { return }
    Task {
      try? await Task.sleep(for: .seconds(0.6))
      if composers.isEmpty { finish(.insert) }
    }
  }

  /// Of the composers on screen with this draft, the words go to this one.
  func isInFront(_ id: UUID) -> Bool { composers.last?.id == id }

  /// A composer that went away is kept only for words on their way to its draft, and a draft's dictation only while there
  /// is something in it.
  private func letGo() {
    guard composers.isEmpty else { return }
    switch phase {
    case .idle:
      composer = nil
      if let draft, Self.drafts[draft] === self { Self.drafts[draft] = nil }
    case .failed: composer = nil
    case .recording, .transcribing: break
    }
  }

  /// Has the model fetch what it needs, unless it is at it.
  func prepare(_ model: any TranscriptionModel) {
    guard preparation == nil else { return }
    preparation = Task {
      let slow = Task {
        try await Task.sleep(for: .seconds(0.4))
        isPreparing = true
      }
      do { try await model.prepare() } catch { onEvent(.failed("prepare: \(Self.name(of: error))")) }
      slow.cancel()
      isPreparing = false
      preparation = nil
    }
  }

  // MARK: Recording

  /// Starts recording for `destination`. The microphone permission must already be granted.
  func start(for destination: PromptInputDictationDestination, in composer: Composer) {
    guard phase == .idle || phase == .failed(.notRecorded) else { return }
    self.composer = composer
    if let draft { Self.drafts[draft] = self }
    self.destination = destination
    levels = []
    loudest = -160
    length = 0
    hasReclaimed = false
    started = Date()
    newestLevelDate = started
    do {
      try PromptInputSound.take(for: self)
      recorder = try record()
    } catch {
      onEvent(.couldNotStart(Self.name(of: error)))
      return fail(.notRecorded)
    }
    phase = .recording
    onEvent(.started)
    prepare(composer.model)
    watch()
    meterTask = Task { [weak self] in
      while Task.isCancelled == false {
        try? await Task.sleep(for: .seconds(Self.levelInterval))
        guard Task.isCancelled == false, let self else { return }
        readLevel()
      }
    }
  }

  /// Stops recording, if it still is, and transcribes the recording.
  func finish(_ outcome: PromptInputDictationOutcome, in composer: Composer? = nil) {
    if let composer { self.composer = composer }
    let isFirst = phase == .recording
    guard isFirst || phase == .failed(.notTranscribed) || phase == .failed(.heardNothing), let recorder else { return }
    let recorded = recorder.isRecording ? recorder.currentTime : length, seen = Date().timeIntervalSince(started)
    if isFirst { stopRecording() }
    let recording = Result { try recorder.read() }
    if isFirst { onEvent(.stopped(recorded: recorded, seen: seen, loudest: loudest, bytes: (try? recording.get())?.count ?? 0)) }
    guard case .success(let audio) = recording, let model = self.composer?.model else {
      if case .failure(let error) = recording { onEvent(.failed("recording: \(Self.name(of: error))")) }
      return fail(.notTranscribed)
    }
    isHolding = false
    cancelsOnRelease = false
    phase = .transcribing(outcome)
    transcribe(audio, with: model, for: outcome)
  }

  private func transcribe(_ audio: Data, with model: any TranscriptionModel, for outcome: PromptInputDictationOutcome) {
    let attempt = attempt, start = Date()
    // It fails when its time is up, whether or not the model lets go of it.
    patienceTask = Task { [weak self, patience] in
      try? await Task.sleep(for: patience)
      guard Task.isCancelled == false, let self, attempt == self.attempt else { return }
      onEvent(.failed("transcribing: took too long"))
      fail(.notTranscribed)
    }
    transcriptionTask = Task {
      do {
        let response = try await model.transcribe(TranscriptionRequest(audio: audio, mediaType: "audio/mp4"))
        guard attempt == self.attempt else { return }
        let text = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
        onEvent(.transcribed(letters: text.count, after: Date().timeIntervalSince(start)))
        guard text.isEmpty == false else {
          let isQuiet = loudest < Self.silence
          onEvent(.failed(isQuiet ? "no words, and it was quiet" : "no words, though it wasn't quiet"))
          return fail(isQuiet ? .heardNothing : .notTranscribed)
        }
        // To the composer on screen by now, as it is now. Without one the words go in the draft: nobody would see them being
        // sent, and a question's answer goes with its composer.
        if composers.isEmpty { composer?.deliver(text, .draft, .insert) } else { composer?.deliver(text, destination, outcome) }
      } catch {
        guard attempt == self.attempt else { return }
        onEvent(.failed("transcribing: \(Self.name(of: error))"))
        fail(.notTranscribed)
      }
    }
  }

  /// Another go at the recording, or at the microphone when there is none.
  func tryAgain(in composer: Composer) {
    if recorder == nil { start(for: destination, in: composer) } else { finish(.insert, in: composer) }
  }

  private func fail(_ failure: Failure) {
    endAttempt()
    stopRecording()
    isHolding = false
    cancelsOnRelease = false
    phase = .failed(failure)
    failures += 1
    letGo()
  }

  /// Throws the recording away, whatever it was doing.
  func cancel() {
    if isActive { onEvent(.cancelled) }
    reset()
  }

  /// Back to rest, once the transcript has been delivered. Only here does the recording go.
  func reset() {
    endAttempt()
    stopRecording()
    recorder?.discard()
    recorder = nil
    phase = .idle
    isHolding = false
    cancelsOnRelease = false
    letGo()
  }

  private func endAttempt() {
    attempt += 1
    transcriptionTask?.cancel()
    transcriptionTask = nil
    patienceTask?.cancel()
    patienceTask = nil
  }

  /// The microphone is let go of. What it recorded stays.
  private func stopRecording() {
    meterTask?.cancel()
    meterTask = nil
    for task in watching { task.cancel() }
    watching = []
    recorder?.stop()
    PromptInputSound.giveBack(from: self)
  }

  private func readLevel() {
    guard let recorder else { return }
    guard recorder.isRecording else {
      // Whatever stopped it, what was said until then is in it.
      onEvent(.disturbed("the recording stopped by itself"))
      return finish(.insert)
    }
    length = recorder.currentTime
    let decibels = recorder.decibels()
    loudest = max(loudest, Double(decibels))
    levels.append(Self.level(decibels: decibels))
    if levels.count > Self.maxLevels {
      levels.removeFirst(levels.count - Self.maxLevels)
    }
    newestLevelDate = Date()
  }

  /// The rest of the app plays sound too, and may change what the session is for while somebody talks.
  private func watch() {
    #if os(iOS)
    let center = NotificationCenter.default
    watching = [
      Task { [weak self] in
        for await note in center.notifications(named: AVAudioSession.interruptionNotification).map({ $0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt }) {
          guard let self else { return }
          guard note == AVAudioSession.InterruptionType.began.rawValue, phase == .recording else { continue }
          onEvent(.disturbed("interrupted"))
          finish(.insert)
        }
      },
      Task { [weak self] in
        for await reason in center.notifications(named: AVAudioSession.routeChangeNotification).map({ $0.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt }) {
          guard let self else { return }
          guard phase == .recording else { continue }
          let session = AVAudioSession.sharedInstance()
          onEvent(.disturbed("route \(reason ?? 0), \(session.category.rawValue), \(session.currentRoute.inputs.first?.portType.rawValue ?? "no input")"))
          guard session.category != .record else { continue }
          // Back once. Whoever takes it again has more use for it, and what was said until then is kept.
          if hasReclaimed { return finish(.insert) }
          hasReclaimed = true
          try? PromptInputSound.claim()
        }
      },
    ]
    #endif
  }

  private nonisolated static func name(of error: any Error) -> String {
    let error = error as NSError
    return "\(error.domain) \(error.code)"
  }

  /// Speech meters roughly between -50 dB, said quietly, and -10 dB, said loudly.
  nonisolated static func level(decibels: Float) -> Double {
    min(max((Double(decibels) + 50) / 40, 0), 1)
  }

  /// The draft with `transcript` added after it, a space between them unless the draft ends in
  /// one or a new line.
  nonisolated static func appending(_ transcript: String, to draft: String) -> String {
    let spoken = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    guard spoken.isEmpty == false else { return draft }
    guard let last = draft.last else { return spoken }
    return last.isWhitespace ? draft + spoken : draft + " " + spoken
  }
}

enum PromptInputDictationError: Error {
  case microphoneUnavailable
}

/// What the composer says above itself while the microphone is held.
enum PromptInputDictationPrompt: Equatable {
  case releaseToSend
  case releaseToCancel
}

/// The dictation's prompt, for the surface drawn around the composer to show above it.
struct PromptInputDictationPromptKey: PreferenceKey {
  static var defaultValue: PromptInputDictationPrompt? { nil }

  static func reduce(value: inout PromptInputDictationPrompt?, nextValue: () -> PromptInputDictationPrompt?) {
    value = value ?? nextValue()
  }
}

private struct PromptInputDictationPromptModifier: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var prompt: PromptInputDictationPrompt?

  func body(content: Content) -> some View {
    content
      .onPreferenceChange(PromptInputDictationPromptKey.self) { prompt in
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { self.prompt = prompt }
      }
      // Behind the composer, so its glass sits on the blur. There only while it shows something: the
      // blur's paused animators kept under every resting composer stall XCTest's wait for an idle app.
      .background {
        if prompt != nil {
          PromptInputDictationPromptView(prompt: prompt)
            .transition(.opacity)
        }
      }
  }
}

// MARK: - Waveform

/// The recording's loudness as bars scrolling in from the trailing edge, newest last; silence is a
/// dotted line.
struct PromptInputDictationWaveform: View {
  let dictation: PromptInputDictation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private let pitch: CGFloat = 4
  private let barWidth: CGFloat = 1.5
  private let edgeFade: CGFloat = 12

  var body: some View {
    let isRecording = dictation.phase == .recording
    // As often as it takes to scroll smoothly: the glass around it is drawn again each time.
    TimelineView(.animation(minimumInterval: 1 / 30, paused: !isRecording || reduceMotion)) { timeline in
      let levels = dictation.levels
      // How far the bars have scrolled toward the next reading.
      let progress = isRecording && !reduceMotion
        ? min(max(timeline.date.timeIntervalSince(dictation.newestLevelDate) / PromptInputDictation.levelInterval, 0), 1)
        : 0
      Canvas { context, size in
        var slot = 0
        while true {
          let x = size.width - barWidth / 2 - (CGFloat(slot) + progress) * pitch
          guard x > -barWidth else { break }
          let index = levels.count - 1 - (reduceMotion ? 0 : slot)
          let level = index >= 0 ? levels[index] : 0
          let height = barWidth + (size.height - barWidth) * level
          let bar = CGRect(x: x - barWidth / 2, y: (size.height - height) / 2, width: barWidth, height: height)
          context.fill(
            Path(roundedRect: bar, cornerRadius: barWidth / 2),
            with: .color(.primary.opacity(0.4 + 0.6 * level))
          )
          slot += 1
        }
      }
    }
    .mask {
      HStack(spacing: 0) {
        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
          .frame(width: edgeFade)
        Color.black
      }
    }
    .opacity(isRecording ? 1 : 0.45)
    .accessibilityHidden(true)
  }
}

/// Turned and faded, for the × that turns in as `+` turns out.
struct PromptInputTurn: ViewModifier {
  let degrees: Double
  let opacity: Double

  func body(content: Content) -> some View {
    content
      .rotationEffect(.degrees(degrees))
      .opacity(opacity)
  }
}

/// A turning arc, for a control waiting on the transcription.
struct PromptInputDictationSpinner: View {
  var body: some View {
    CircularLoader()
      .accessibilityElement()
      .accessibilityLabel("Transcribing")
  }
}

// MARK: - Prompt

/// "Release to send" above the composer while holding to talk, over a band that blurs the
/// conversation behind it.
struct PromptInputDictationPromptView: View {
  let prompt: PromptInputDictationPrompt?

  private let bandHeight: CGFloat = 230
  private let bandTopRamp: CGFloat = 110
  /// The band carries on this far below the composer, down past the home indicator, so it has
  /// no bottom edge.
  private let bandOverhang: CGFloat = 80
  /// The prompt's baseline sits this far above the composer.
  private let promptGap: CGFloat = 30

  var body: some View {
    Color.clear
      .background(alignment: .bottom) { band }
      .overlay(alignment: .top) { label }
      .allowsHitTesting(false)
  }

  private var showsBand: Bool { prompt != nil }

  @ViewBuilder
  private var band: some View {
    #if os(iOS)
    PromptInputProgressiveBlur(
      topRamp: bandTopRamp,
      bottomRamp: 0,
      progress: showsBand ? 1 : 0,
      duration: 0.3,
      strength: 0.5
    )
    .overlay { wash.opacity(showsBand ? 1 : 0) }
    .frame(height: bandHeight + bandOverhang)
    .containerRelativeFrame(.horizontal)
    .offset(y: bandOverhang)
    #else
    Rectangle()
      .fill(.regularMaterial)
      .overlay { wash }
      .mask(LinearGradient(
        stops: [.init(color: .clear, location: 0), .init(color: .black, location: rampEnd)],
        startPoint: .top,
        endPoint: .bottom
      ))
      .frame(height: bandHeight + bandOverhang)
      .containerRelativeFrame(.horizontal)
      .offset(y: bandOverhang)
      .opacity(showsBand ? 1 : 0)
    #endif
  }

  /// Where the band reaches full strength, as a share of its height.
  private var rampEnd: CGFloat { bandTopRamp / (bandHeight + bandOverhang) }

  /// The background, washed over the blur so the band fades the conversation out rather than
  /// tinting it grey.
  private var wash: some View {
    LinearGradient(
      stops: [
        .init(color: .platformBackground.opacity(0), location: 0),
        .init(color: .platformBackground.opacity(0.6), location: rampEnd),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  @ViewBuilder
  private var label: some View {
    if let prompt {
      Text(text(for: prompt))
        .font(.subheadline)
        .foregroundStyle(prompt == .releaseToCancel ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
        .id(prompt)
        .transition(.opacity)
        .fixedSize()
        // Hangs above the composer's top edge, its bottom `promptGap` clear of it.
        .frame(height: 0, alignment: .bottom)
        .offset(y: -promptGap)
    }
  }

  private func text(for prompt: PromptInputDictationPrompt) -> String {
    switch prompt {
    case .releaseToSend: "Release to send"
    case .releaseToCancel: "Release to cancel"
    }
  }
}
