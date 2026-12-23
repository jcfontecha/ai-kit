import Foundation

public protocol TranscriptionModel: Sendable {
  var id: String { get }
  func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResponse
  /// Fetches ahead of time what a transcription needs, such as its language, so the first one doesn't
  /// wait for it. Returns at once when there is nothing to fetch, which is the default.
  func prepare() async throws
}

public extension TranscriptionModel {
  func prepare() async throws {}
}
