#if os(macOS)
import SwiftUI

extension View {
  /// Under the pointer, a control in the composer's row lights a soft shape behind it, like a toolbar
  /// item. Plain glyphs on the composer's glass rather than glass of their own: no glass on glass.
  func promptInputHoverHighlight(in shape: some Shape = Circle()) -> some View {
    modifier(PromptInputHoverHighlight(shape: AnyShape(shape)))
  }
}

private struct PromptInputHoverHighlight: ViewModifier {
  let shape: AnyShape

  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  func body(content: Content) -> some View {
    content
      .background {
        shape.fill(.primary.opacity(isHovered && isEnabled ? 0.08 : 0))
      }
      .onHover { isHovered = $0 }
      .animation(.easeOut(duration: 0.12), value: isHovered)
  }
}
#endif
