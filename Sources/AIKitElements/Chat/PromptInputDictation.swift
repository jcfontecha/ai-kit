import AVFoundation
import AIKit
import SwiftUI

public extension View {
  /// Puts a microphone in the composer that dictates into it, transcribing with `model`.
  ///
  /// Tap the microphone to talk hands-free: the composer turns into one row of cancel, a live
  /// waveform, stop and send. Stop puts what was said into the field to edit; send sends it.
  /// Hold the microphone instead to talk while pressing: let go to send, or slide onto the left
  /// half and let go to cancel.
  ///
  /// The app needs `NSMicrophoneUsageDescription` in its Info.plist, and on macOS the audio input
  /// entitlement when sandboxed.
  func promptInputDictation(_ model: any TranscriptionModel) -> some View {
    environment(\.promptInputDictationModel, model)
  }
}

private struct PromptInputDictationModelKey: EnvironmentKey {
  static var defaultValue: (any TranscriptionModel)? { nil }
}

extension EnvironmentValues {
  var promptInputDictationModel: (any TranscriptionModel)? {
    get { self[PromptInputDictationModelKey.self] }
    set { self[PromptInputDictationModelKey.self] = newValue }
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

/// A dictation in the composer: the microphone recording, how loud it is, and its transcription.
@MainActor
@Observable
final class PromptInputDictation {
  enum Phase: Equatable {
    case idle
    case recording
    case transcribing(PromptInputDictationOutcome)
    /// Transcribing failed. The recording is kept for another try.
    case failed
  }

  private(set) var phase: Phase = .idle
  private(set) var destination = PromptInputDictationDestination.draft
  /// The finger that started the recording is still down past the hold delay: letting go sends.
  var isHolding = false
  /// Holding, the finger is over the composer's left half: letting go cancels.
  var cancelsOnRelease = false
  /// Bumped each time transcribing fails.
  private(set) var failures = 0
  /// The recording's loudness, 0 to 1, oldest first; only as many as the waveform can show.
  private(set) var levels: [Double] = []
  /// When the newest level was read, so the waveform can scroll smoothly until the next.
  private(set) var newestLevelDate = Date()

  /// How often the loudness is read; the waveform moves one bar per reading.
  static let levelInterval: TimeInterval = 0.06
  private static let maxLevels = 200

  private var recorder: AVAudioRecorder?
  private var recording: Data?
  private var meterTask: Task<Void, Never>?
  private var transcriptionTask: Task<Void, Never>?

  var isActive: Bool { phase != .idle }

  /// Starts recording for `destination`. The microphone permission must already be granted.
  func start(for destination: PromptInputDictationDestination) throws {
    guard phase == .idle else { return }
    #if os(iOS)
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.record, mode: .default)
    try session.setActive(true)
    #endif
    let url = FileManager.default.temporaryDirectory
      .appending(path: "aikit-dictation-\(UUID().uuidString).m4a")
    let recorder: AVAudioRecorder
    do {
      recorder = try AVAudioRecorder(url: url, settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
      ])
      recorder.isMeteringEnabled = true
      guard recorder.record() else { throw PromptInputDictationError.microphoneUnavailable }
    } catch {
      // Not recording after all: hand the session back so other apps' audio resumes.
      deactivateAudioSession()
      throw error
    }
    self.recorder = recorder
    levels = []
    newestLevelDate = Date()
    self.destination = destination
    phase = .recording
    meterTask = Task { [weak self] in
      while Task.isCancelled == false {
        try? await Task.sleep(for: .seconds(Self.levelInterval))
        self?.readLevel()
      }
    }
  }

  /// Stops recording, if it still is, and transcribes the recording with `model`. `deliver` gets
  /// the text; it resets the dictation itself, so it can animate that with the text landing.
  func finish(
    _ outcome: PromptInputDictationOutcome,
    with model: any TranscriptionModel,
    deliver: @escaping @MainActor (String) -> Void
  ) {
    guard phase == .recording || phase == .failed else { return }
    if phase == .recording {
      do {
        recording = try stopRecording()
      } catch {
        cancel()
        failures += 1
        return
      }
    }
    guard let recording else { return }
    isHolding = false
    cancelsOnRelease = false
    phase = .transcribing(outcome)
    transcriptionTask = Task { [weak self] in
      do {
        let response = try await model.transcribe(TranscriptionRequest(audio: recording, mediaType: "audio/mp4"))
        guard Task.isCancelled == false else { return }
        deliver(response.text)
      } catch {
        guard Task.isCancelled == false, let self else { return }
        self.phase = .failed
        self.failures += 1
      }
    }
  }

  /// Throws the recording away, whatever it was doing.
  func cancel() {
    transcriptionTask?.cancel()
    if let recorder {
      recorder.stop()
      recorder.deleteRecording()
      deactivateAudioSession()
    }
    reset()
  }

  /// Back to rest, once the transcript has been delivered.
  func reset() {
    meterTask?.cancel()
    meterTask = nil
    transcriptionTask = nil
    recorder = nil
    recording = nil
    phase = .idle
    isHolding = false
    cancelsOnRelease = false
  }

  private func stopRecording() throws -> Data {
    meterTask?.cancel()
    meterTask = nil
    guard let recorder else { throw PromptInputDictationError.microphoneUnavailable }
    recorder.stop()
    defer {
      recorder.deleteRecording()
      self.recorder = nil
      deactivateAudioSession()
    }
    return try Data(contentsOf: recorder.url)
  }

  private func readLevel() {
    guard let recorder, recorder.isRecording else { return }
    recorder.updateMeters()
    levels.append(Self.level(decibels: recorder.averagePower(forChannel: 0)))
    if levels.count > Self.maxLevels {
      levels.removeFirst(levels.count - Self.maxLevels)
    }
    newestLevelDate = Date()
  }

  private func deactivateAudioSession() {
    #if os(iOS)
    // Other apps' audio resumes; failing to hand the session back changes nothing for this app.
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    #endif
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

/// What the composer says above itself while dictating.
enum PromptInputDictationPrompt: Equatable {
  case releaseToSend
  case releaseToCancel
  case transcriptionFailed

  /// Holding to talk, the conversation behind the prompt blurs.
  var blursBehind: Bool { self != .transcriptionFailed }
}

/// The dictation's prompt, for the surface drawn around the composer to show above it.
struct PromptInputDictationPromptKey: PreferenceKey {
  static var defaultValue: PromptInputDictationPrompt? { nil }

  static func reduce(value: inout PromptInputDictationPrompt?, nextValue: () -> PromptInputDictationPrompt?) {
    value = value ?? nextValue()
  }
}

// MARK: - Waveform

/// The recording's loudness as bars scrolling in from the trailing edge, newest last; silence is a
/// dotted line.
struct PromptInputDictationWaveform: View {
  let dictation: PromptInputDictation

  private let pitch: CGFloat = 4
  private let barWidth: CGFloat = 1.5
  private let edgeFade: CGFloat = 12

  var body: some View {
    let isRecording = dictation.phase == .recording
    TimelineView(.animation(paused: isRecording == false)) { timeline in
      let levels = dictation.levels
      // How far the bars have scrolled toward the next reading.
      let progress = isRecording
        ? min(max(timeline.date.timeIntervalSince(dictation.newestLevelDate) / PromptInputDictation.levelInterval, 0), 1)
        : 0
      Canvas { context, size in
        var slot = 0
        while true {
          let x = size.width - barWidth / 2 - (CGFloat(slot) + progress) * pitch
          guard x > -barWidth else { break }
          let index = levels.count - 1 - slot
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
/// conversation behind it; or why the transcription didn't come back.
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

  private var showsBand: Bool { prompt?.blursBehind == true }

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
    case .transcriptionFailed: "Couldn't transcribe. Try again."
    }
  }
}
