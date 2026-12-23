import AIKit
import XCTest
@testable import AIKitElements

final class PromptInputDictationTests: XCTestCase {
  func testTranscriptFillsAnEmptyDraft() {
    XCTAssertEqual(PromptInputDictation.appending(" Ship it. \n", to: ""), "Ship it.")
  }

  func testTranscriptFollowsTheDraftAfterASpace() {
    XCTAssertEqual(PromptInputDictation.appending("Ship it.", to: "Looks good."), "Looks good. Ship it.")
  }

  func testTranscriptAddsNoSpaceAfterWhitespace() {
    XCTAssertEqual(PromptInputDictation.appending("Ship it.", to: "Looks good. "), "Looks good. Ship it.")
    XCTAssertEqual(PromptInputDictation.appending("Ship it.", to: "Note:\n"), "Note:\nShip it.")
  }

  func testSilenceLeavesTheDraftAlone() {
    XCTAssertEqual(PromptInputDictation.appending("  \n", to: "Looks good."), "Looks good.")
    XCTAssertEqual(PromptInputDictation.appending("", to: ""), "")
  }

  func testLevelSpansQuietToLoudSpeech() {
    XCTAssertEqual(PromptInputDictation.level(decibels: -160), 0)
    XCTAssertEqual(PromptInputDictation.level(decibels: -50), 0)
    XCTAssertEqual(PromptInputDictation.level(decibels: -30), 0.5, accuracy: 0.0001)
    XCTAssertEqual(PromptInputDictation.level(decibels: -10), 1)
    XCTAssertEqual(PromptInputDictation.level(decibels: 0), 1)
  }

  func testWordsGoWhereTheDictationWasStarted() {
    let store = AskUserQuestion(id: "store", header: "Cache", question: "Which store?", options: [.init("SQLite")])
    let asked = AskUserQuestionRequest(id: "first", questions: [store])
    // A question that arrives while the draft is dictated doesn't take its words.
    XCTAssertNil(PromptInputDictationDestination(question: nil, in: nil).question(in: asked))

    let answer = PromptInputDictationDestination(question: store, in: asked)
    XCTAssertEqual(answer.question(in: asked)?.id, "store")
    XCTAssertNil(answer.question(in: nil))
    XCTAssertNil(answer.question(in: AskUserQuestionRequest(id: "second", questions: [store])))
  }
}

/// What becomes of a recording. The person is told whenever its words don't come.
@MainActor
final class PromptInputDictationKeepingTests: XCTestCase {
  private final class Recorder: PromptInputRecorder {
    var isRecording = true
    var currentTime: TimeInterval = 12
    var level: Float = -20
    var file: Data? = Data("spoken".utf8)
    private(set) var isGone = false

    func decibels() -> Float { level }
    func stop() { (isRecording, currentTime) = (false, 0) }
    func read() throws -> Data {
      guard let file, !isGone else { throw CocoaError(.fileReadNoSuchFile) }
      return file
    }
    func discard() {
      stop()
      isGone = true
    }
  }

  /// Never answers, and never lets go.
  private struct Stuck: TranscriptionModel {
    let id = "stuck"
    let answer = AsyncStream<String>.makeStream()

    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResponse {
      let stream = answer.stream
      let words = await Task.detached { await stream.first { _ in true } }.value
      return TranscriptionResponse(text: words ?? "")
    }
  }

  private actor Model: TranscriptionModel {
    nonisolated let id = "test"
    var answers: [Result<String, CocoaError>]
    private(set) var heard: [Data] = []

    init(_ answers: Result<String, CocoaError>...) { self.answers = answers }

    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResponse {
      heard.append(request.audio)
      return TranscriptionResponse(text: try answers.removeFirst().get())
    }
  }

  private var recorder = Recorder()
  private var events: [PromptInputDictation.Event] = []
  private var delivered: [String] = []
  private var outcomes: [PromptInputDictationOutcome] = []

  private func dictation(
    _ model: any TranscriptionModel, patience: Duration = .seconds(90)
  ) -> (PromptInputDictation, PromptInputDictation.Composer) {
    recorder = Recorder()
    let dictation = PromptInputDictation(onEvent: { self.events.append($0) }, patience: patience) { self.recorder }
    let composer = PromptInputDictation.Composer(model: model) { [weak dictation] text, outcome in
      self.delivered.append(text)
      self.outcomes.append(outcome)
      dictation?.reset()
    }
    dictation.appeared(composer)
    return (dictation, composer)
  }

  private func until(_ condition: () async -> Bool) async throws {
    for _ in 0..<300 {
      if await condition() { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("It never happened.")
  }

  func testTheWordsLand() async throws {
    let (dictation, composer) = dictation(Model(.success(" Three days in Lisbon. ")))
    dictation.start(for: .draft, in: composer)
    XCTAssertEqual(dictation.phase, .recording)
    dictation.finish(.send)
    try await until { dictation.phase == .idle }
    XCTAssertEqual(delivered, ["Three days in Lisbon."])
    XCTAssertEqual(outcomes, [.send])
    XCTAssertEqual(events.first, .started)
    XCTAssertTrue(events.contains { if case .stopped(recorded: 12, _, _, bytes: 6) = $0 { true } else { false } })
    XCTAssertTrue(events.contains { if case .transcribed(letters: 21, _) = $0 { true } else { false } })
    XCTAssertTrue(recorder.isGone)
  }

  func testNoWordsIsSaid() async throws {
    let model = Model(.success(""), .success("Now they came."))
    let (dictation, composer) = dictation(model)
    dictation.start(for: .draft, in: composer)
    try await until { dictation.levels.isEmpty == false }
    dictation.finish(.insert)
    try await until { dictation.phase == .failed(.notTranscribed) }
    XCTAssertNotNil(dictation.message)
    // The same recording again.
    dictation.tryAgain(in: composer)
    try await until { dictation.phase == .idle }
    XCTAssertEqual(delivered, ["Now they came."])
    let heard = await model.heard
    XCTAssertEqual(heard, [Data("spoken".utf8), Data("spoken".utf8)])
  }

  func testASilentRecordingIsSaidAndKept() async throws {
    let (dictation, composer) = dictation(Model(.success(" "), .success("Very quietly.")))
    recorder.level = -160
    dictation.start(for: .draft, in: composer)
    try await until { dictation.levels.isEmpty == false }
    dictation.finish(.send)
    try await until { dictation.phase == .failed(.heardNothing) }
    XCTAssertTrue(events.contains(.failed("no words, and it was quiet")))
    // How loud it was doesn't prove that nobody spoke.
    XCTAssertFalse(recorder.isGone)
    dictation.tryAgain(in: composer)
    try await until { dictation.phase == .idle }
    XCTAssertEqual(delivered, ["Very quietly."])
  }

  func testAFailureKeepsTheRecording() async throws {
    let (dictation, composer) = dictation(Model(.failure(CocoaError(.featureUnsupported)), .success("Kept.")))
    dictation.start(for: .draft, in: composer)
    dictation.finish(.insert)
    try await until { dictation.phase == .failed(.notTranscribed) }
    // Also when the composer went away, for the next one.
    dictation.disappeared()
    dictation.appeared(composer)
    dictation.tryAgain(in: composer)
    try await until { dictation.phase == .idle }
    XCTAssertEqual(delivered, ["Kept."])
  }

  func testAFileThatCannotBeReadIsKept() async throws {
    let (dictation, composer) = dictation(Model(.success("There after all.")))
    recorder.file = nil
    dictation.start(for: .draft, in: composer)
    dictation.finish(.insert)
    XCTAssertEqual(dictation.phase, .failed(.notTranscribed))
    XCTAssertTrue(events.contains { if case .stopped(recorded: 12, _, _, bytes: 0) = $0 { true } else { false } })
    XCTAssertTrue(events.contains { if case .failed(let why) = $0 { why.hasPrefix("recording: ") } else { false } })
    recorder.file = Data("spoken".utf8)
    dictation.tryAgain(in: composer)
    try await until { dictation.phase == .idle }
    XCTAssertEqual(delivered, ["There after all."])
  }

  func testAModelThatNeverAnswersFailsInTime() async throws {
    let model = Stuck()
    let (dictation, composer) = dictation(model, patience: .milliseconds(100))
    dictation.start(for: .draft, in: composer)
    dictation.finish(.insert)
    try await until { dictation.phase == .failed(.notTranscribed) }
    XCTAssertFalse(recorder.isGone)
    // What it says after all is of an attempt that is over.
    model.answer.continuation.yield("Too late.")
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(dictation.phase, .failed(.notTranscribed))
    XCTAssertTrue(delivered.isEmpty)
    dictation.cancel()
    XCTAssertTrue(recorder.isGone)
  }

  func testOneRecordsAtATime() async throws {
    let (first, composer) = dictation(Model(.success("The first.")))
    first.start(for: .draft, in: composer)
    let second = PromptInputDictation(onEvent: { _ in }) { Recorder() }
    second.start(for: .draft, in: composer)
    XCTAssertEqual(second.phase, .recording)
    try await until { first.phase == .idle }
    XCTAssertEqual(delivered, ["The first."])
    XCTAssertEqual(second.phase, .recording)
    second.cancel()
  }

  func testAMicrophoneThatDoesNotStartIsSaid() {
    let dictation = PromptInputDictation(onEvent: { self.events.append($0) }) { throw PromptInputDictationError.microphoneUnavailable }
    dictation.start(for: .draft, in: .init(model: Model()) { _, _ in })
    XCTAssertEqual(dictation.phase, .failed(.notRecorded))
    XCTAssertTrue(events.contains { if case .couldNotStart = $0 { true } else { false } })
  }

  func testWhatWasSaidLandsWhenSomethingElseStopsTheMicrophone() async throws {
    let (dictation, composer) = dictation(Model(.success("Until the call.")))
    dictation.start(for: .draft, in: composer)
    try await until { dictation.levels.isEmpty == false }
    recorder.stop()
    try await until { dictation.phase == .idle }
    XCTAssertEqual(delivered, ["Until the call."])
    // As long as it had recorded, though it says 0 by then.
    XCTAssertTrue(events.contains { if case .stopped(recorded: 12, _, _, _) = $0 { true } else { false } })
    XCTAssertEqual(outcomes, [.insert])
  }

  func testWhatWasSaidLandsWhenTheComposerGoes() async throws {
    let (dictation, composer) = dictation(Model(.success("Before it closed.")))
    dictation.start(for: .draft, in: composer)
    // One made anew takes its place, and it goes on.
    dictation.appeared(composer)
    dictation.disappeared()
    try await Task.sleep(for: .seconds(0.8))
    XCTAssertEqual(dictation.phase, .recording)
    dictation.disappeared()
    try await until { dictation.phase == .idle }
    XCTAssertEqual(delivered, ["Before it closed."])
    // Nobody saw it being sent.
    XCTAssertEqual(outcomes, [.insert])
  }

  func testCancelThrowsItAway() async throws {
    let (dictation, composer) = dictation(Model(.success("Never mind.")))
    dictation.start(for: .draft, in: composer)
    dictation.finish(.insert)
    dictation.cancel()
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(dictation.phase, .idle)
    XCTAssertTrue(delivered.isEmpty)
  }
}
