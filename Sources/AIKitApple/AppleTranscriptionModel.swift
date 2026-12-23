import AVFoundation
import Foundation
import Speech
import AIKitProviders

/// Transcribes speech on device with the system's speech model. The audio never leaves the
/// device; the first transcription in a language downloads that language's model.
struct AppleTranscriptionModel: TranscriptionModel, Sendable {
  let id = "apple/speech"
  let locale: Locale

  func prepare() async throws { _ = try await transcriber() }

  func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResponse {
    let transcriber = try await transcriber()

    // The analyzer reads audio from a file.
    let url = FileManager.default.temporaryDirectory
      .appending(path: "aikit-transcription-\(UUID().uuidString).\(fileExtension(for: request.mediaType))")
    try request.audio.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try AVAudioFile(forReading: url)

    let analyzer = SpeechAnalyzer(modules: [transcriber])
    async let transcript = transcriber.results.reduce(into: "") { text, result in
      text += String(result.text.characters)
    }
    if let end = try await analyzer.analyzeSequence(from: file) {
      try await analyzer.finalizeAndFinish(through: end)
    } else {
      await analyzer.cancelAndFinishNow()
    }
    return TranscriptionResponse(
      text: try await transcript.trimmingCharacters(in: .whitespacesAndNewlines),
      modelID: id
    )
  }

  /// Ready to use, its language on the device.
  private func transcriber() async throws -> SpeechTranscriber {
    guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
      throw AppleTranscriptionError.unsupportedLocale(locale.identifier)
    }
    try await AppleSpeechLanguages.shared.fetch(supported)
    return SpeechTranscriber(locale: supported, preset: .transcription)
  }

  private func fileExtension(for mediaType: String?) -> String {
    switch mediaType?.lowercased() {
    case "audio/mpeg", "audio/mp3": "mp3"
    case "audio/wav", "audio/x-wav", "audio/wave": "wav"
    case "audio/aiff", "audio/x-aiff": "aiff"
    case "audio/flac", "audio/x-flac": "flac"
    case "audio/caf", "audio/x-caf": "caf"
    default: "m4a"
    }
  }
}

public enum AppleTranscriptionError: Error, Equatable, LocalizedError {
  /// The system's speech model doesn't transcribe this language.
  case unsupportedLocale(String)

  public var errorDescription: String? {
    switch self {
    case .unsupportedLocale(let identifier):
      "On-device transcription doesn't support \(identifier)."
    }
  }
}

/// Fetches each language once, for everything that waits for it. One that couldn't be fetched is tried again the next time.
private actor AppleSpeechLanguages {
  static let shared = AppleSpeechLanguages()
  private var fetches: [String: Task<Void, any Error>] = [:]

  func fetch(_ locale: Locale) async throws {
    let fetch = fetches[locale.identifier] ?? Task {
      let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
      try await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
    }
    fetches[locale.identifier] = fetch
    do {
      try await fetch.value
    } catch {
      if fetches[locale.identifier] == fetch { fetches[locale.identifier] = nil }
      throw error
    }
  }
}
