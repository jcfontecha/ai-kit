import SwiftUI
import AIKit
import AIKitElements

/// The composer's `+` menu in the chat demos. Photos attaches what's picked; Camera and Files are mocks.
struct DemoAddMenu: View {
  @Binding var attachments: [ChatFilePart]

  var body: some View {
    Button("Camera", systemImage: "camera") {}
    PromptInputPhotosButton { images in
      attachments.append(contentsOf: images.compactMap(Self.attachment))
    }
    Button("Files", systemImage: "paperclip") {}
  }

  private static func attachment(from image: PlatformImage) -> ChatFilePart? {
    #if canImport(UIKit)
    guard let data = image.jpegData(compressionQuality: 0.8) else { return nil }
    #else
    guard let tiff = image.tiffRepresentation,
          let data = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [:]) else { return nil }
    #endif
    return ChatFilePart(data: .data(data), filename: nil, mediaType: "image/jpeg")
  }
}

enum DemoModels {
  static let all: [PromptInputModel] = [
    .init(id: "openai/gpt-5-mini", name: "GPT-5 mini", reasoningLevels: ["Minimal", "Low", "Medium", "High"]),
    .init(id: "anthropic/claude-sonnet-4.5", name: "Sonnet 4.5", reasoningLevels: ["Off", "Low", "Medium", "High", "Max"]),
    .init(id: "google/gemini-2.5-flash", name: "Gemini Flash"),
  ]

  static let initialSelection = PromptInputModelSelection(modelID: "openai/gpt-5-mini", reasoningLevel: "High")
}
