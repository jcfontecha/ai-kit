import SwiftUI

public extension View {
  /// A glass pill centered above the composer, showing `label`, while `isPresented`. Tapping it
  /// unfolds the pill in place into a glass panel holding `content`, drawn over the conversation;
  /// any tap, inside the panel or out, folds it back. Each call adds a pill; they sit side by side
  /// in the order written, and one unfolds at a time.
  func promptInputAccessory<Label: View, Content: View>(
    isPresented: Bool,
    @ViewBuilder label: () -> Label,
    @ViewBuilder content: () -> Content
  ) -> some View {
    modifier(PromptInputAccessoryModifier(
      isPresented: isPresented,
      label: AnyView(label()),
      content: AnyView(content())
    ))
  }
}

struct PromptInputAccessoryStore: Identifiable, @unchecked Sendable {
  var id: UUID
  var label: AnyView
  var content: AnyView
}

/// Gives each accessory an identity that lasts as long as the modifier's place in the view, so
/// its pill keeps its glass while others come and go.
private struct PromptInputAccessoryModifier: ViewModifier {
  let isPresented: Bool
  let label: AnyView
  let content: AnyView

  @State private var id = UUID()

  func body(content view: Content) -> some View {
    view.transformEnvironment(\.promptInputAccessories) { accessories in
      guard isPresented else { return }
      // Outer modifiers write first, so inserting at the front keeps the order they're written in.
      accessories.insert(PromptInputAccessoryStore(id: id, label: label, content: content), at: 0)
    }
  }
}

private struct PromptInputAccessoriesKey: EnvironmentKey {
  static let defaultValue: [PromptInputAccessoryStore] = []
}

extension EnvironmentValues {
  var promptInputAccessories: [PromptInputAccessoryStore] {
    get { self[PromptInputAccessoriesKey.self] }
    set { self[PromptInputAccessoriesKey.self] = newValue }
  }
}

/// The accessories' row above the composer: the pills, or the panel one of them unfolds into. The
/// row keeps the pills' height either way; the panel grows up out of it over the conversation, so
/// opening it never moves the composer or the messages.
struct PromptInputAccessoryRow: View {
  let accessories: [PromptInputAccessoryStore]
  @Binding var expandedID: UUID?

  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var glassNamespace

  static let pillHeight: CGFloat = 36
  /// The panel lines up with the resting composer.
  private let panelInset: CGFloat = 12
  private let panelCornerRadius: CGFloat = 24
  private let panelMaxHeight: CGFloat = 320

  @State private var panelContentHeights: [UUID: CGFloat] = [:]

  var body: some View {
    Color.clear
      .frame(height: Self.pillHeight)
      .overlay(alignment: .bottom) {
        GlassEffectContainer {
          if let expanded = accessories.first(where: { $0.id == expandedID }) {
            panel(expanded)
          } else {
            HStack(spacing: 8) {
              ForEach(accessories) { pill($0) }
            }
          }
        }
      }
  }

  private func pill(_ accessory: PromptInputAccessoryStore) -> some View {
    Button {
      setExpandedID(accessory.id)
    } label: {
      accessory.label
        .font(.subheadline.weight(.medium))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: Self.pillHeight)
        .contentShape(.capsule)
    }
    .buttonStyle(.plain)
    .glassEffect(PromptInputSurface.glass(theme: chatTheme), in: .capsule)
    .glassEffectID(accessory.id, in: glassNamespace)
  }

  private func panel(_ accessory: PromptInputAccessoryStore) -> some View {
    ScrollView {
      accessory.content
        .padding(6)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { panelContentHeights[accessory.id] = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(height: min(panelContentHeights[accessory.id] ?? 0, panelMaxHeight))
    .clipShape(.rect(cornerRadius: panelCornerRadius))
    .glassEffect(PromptInputSurface.glass(theme: chatTheme, interactive: false), in: .rect(cornerRadius: panelCornerRadius))
    .glassEffectID(accessory.id, in: glassNamespace)
    // Whatever the tap was for, the panel has done its job.
    .simultaneousGesture(TapGesture().onEnded { setExpandedID(nil) })
    .accessibilityAction(.escape) { setExpandedID(nil) }
    .padding(.horizontal, panelInset)
  }

  private func setExpandedID(_ id: UUID?) {
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
      expandedID = id
    }
  }
}
