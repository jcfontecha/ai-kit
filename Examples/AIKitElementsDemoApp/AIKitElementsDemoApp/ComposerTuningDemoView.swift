import SwiftUI
import AIKitElements

/// The long chat with sliders for the composer's surface, to pick values against real content.
struct ComposerTuningDemoView: View {
  @State private var restingTint = 0.55
  @State private var openTint = 0.55
  @State private var openFrost = 0.55

  var body: some View {
    LongChatWithImagesDemoView()
      .chatTheme(ChatTheme(composer: .init(
        restingTintOpacity: restingTint,
        openTintOpacity: openTint,
        openFrost: openFrost
      )))
      .safeAreaInset(edge: .top, spacing: 0) {
        VStack(spacing: 6) {
          slider("Tint at rest", value: $restingTint)
          slider("Tint open", value: $openTint)
          slider("Frost open", value: $openFrost)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
      }
  }

  private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double> = 0...1) -> some View {
    HStack(spacing: 10) {
      Text(title)
        .font(.footnote)
        .frame(width: 84, alignment: .leading)
      Slider(value: value, in: range)
      Text(value.wrappedValue, format: .number.precision(.fractionLength(2)))
        .font(.footnote.monospacedDigit())
        .frame(width: 36, alignment: .trailing)
    }
  }
}
