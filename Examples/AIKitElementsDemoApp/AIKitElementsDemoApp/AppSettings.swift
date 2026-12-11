import SwiftUI

enum AppSettings {
  static let openRouterAPIKeyKey = "openrouter_api_key"
  static let openRouterModelIDKey = "openrouter_model_id"
  /// Prototype: whether resting attachments show through the composer's glass or are cut off at its edge.
  static let attachmentsShowThroughGlassKey = "prototype_attachments_show_through_glass"

  static let defaultOpenRouterModelID = "openai/gpt-5-mini"
}
