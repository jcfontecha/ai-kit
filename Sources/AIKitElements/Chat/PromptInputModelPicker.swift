import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// A model the composer's model picker offers.
public struct PromptInputModel: Identifiable, Hashable, Sendable {
  public var id: String
  public var name: String
  /// The reasoning levels this model supports, lowest first. Empty when the model has none.
  public var reasoningLevels: [String]

  public init(id: String, name: String, reasoningLevels: [String] = []) {
    self.id = id
    self.name = name
    self.reasoningLevels = reasoningLevels
  }
}

/// The model and reasoning level the composer's model picker has selected.
public struct PromptInputModelSelection: Hashable, Sendable {
  public var modelID: String
  public var reasoningLevel: String?

  public init(modelID: String, reasoningLevel: String? = nil) {
    self.modelID = modelID
    self.reasoningLevel = reasoningLevel
  }
}

struct PromptInputModelPickerConfiguration {
  var models: [PromptInputModel]
  var selection: Binding<PromptInputModelSelection>
}

private struct PromptInputModelPickerKey: EnvironmentKey {
  static var defaultValue: PromptInputModelPickerConfiguration? { nil }
}

private struct PromptInputAddMenuKey: EnvironmentKey {
  static var defaultValue: AnyView? { nil }
}

private struct PromptInputRestingControlKey: EnvironmentKey {
  static var defaultValue: AnyView? { nil }
}

extension EnvironmentValues {
  var promptInputModelPicker: PromptInputModelPickerConfiguration? {
    get { self[PromptInputModelPickerKey.self] }
    set { self[PromptInputModelPickerKey.self] = newValue }
  }

  var promptInputAddMenu: AnyView? {
    get { self[PromptInputAddMenuKey.self] }
    set { self[PromptInputAddMenuKey.self] = newValue }
  }

  var promptInputRestingControl: AnyView? {
    get { self[PromptInputRestingControlKey.self] }
    set { self[PromptInputRestingControlKey.self] = newValue }
  }
}

public extension View {
  /// Shows the selected model and reasoning level in the composer. Tapping it blurs a band of the
  /// screen and lifts the model into a title, with a stepped slider for its reasoning level below;
  /// the title opens a list of the other models. On macOS it opens a menu: the models, then the
  /// selected model's reasoning levels.
  func promptInputModelPicker(
    _ models: [PromptInputModel],
    selection: Binding<PromptInputModelSelection>
  ) -> some View {
    environment(\.promptInputModelPicker, .init(models: models, selection: selection))
  }

  /// The menu the composer's `+` button opens. Give it `Button`s with a title and an SF Symbol, and
  /// ``PromptInputPhotosButton`` for photos. On iOS the menu is drawn over the keyboard in the
  /// composer's own style; each button closes it.
  func promptInputAddMenu<MenuContent: View>(@ViewBuilder _ content: () -> MenuContent) -> some View {
    environment(\.promptInputAddMenu, AnyView(content()))
  }

  /// A control in the `+` button's place while the field doesn't have the keyboard (at rest, or
  /// holding a draft), such as a button that opens the whole conversation from a composer standing
  /// on its own. `+` takes the place back while the field has the keyboard.
  func promptInputRestingControl<Control: View>(@ViewBuilder _ control: () -> Control) -> some View {
    environment(\.promptInputRestingControl, AnyView(control()))
  }
}

// MARK: - Label

/// The model and level shown in the composer's bottom row.
struct PromptInputModelLabel: View {
  let configuration: PromptInputModelPickerConfiguration
  let controlForeground: Color
  let controlBackground: Color

  @Environment(\.chatTheme) private var chatTheme
  #if os(iOS)
  @State private var isPresented: Bool = false
  /// Handed on to the picker, which is drawn outside this view's hierarchy.
  @Environment(\.self) private var environment
  @State private var presenter = PromptInputOverlayPresenter()
  @State private var anchor = PromptInputOverlayAnchor()
  #endif

  var body: some View {
    #if os(macOS)
    Menu {
      PromptInputModelMenu(configuration: configuration)
    } label: {
      HStack(spacing: 4) {
        PromptInputModelTitle(
          model: configuration.selectedModel,
          level: configuration.selection.wrappedValue.reasoningLevel
        )
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      .font(PromptInputModelPickerMetrics.labelFont)
      .padding(.horizontal, 10)
      .frame(height: chatTheme.composer.metrics.controlSize)
      .contentShape(.capsule)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .promptInputHoverHighlight(in: Capsule())
    .frame(maxHeight: .infinity)
    .accessibilityLabel("Model")
    .accessibilityValue(configuration.accessibilityValue)
    #else
    Button(action: present) {
      PromptInputModelTitle(
        model: configuration.selectedModel,
        level: configuration.selection.wrappedValue.reasoningLevel
      )
      .font(PromptInputModelPickerMetrics.labelFont)
      .padding(.horizontal, 6)
      .frame(maxHeight: .infinity)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .opacity(isPresented ? 0 : 1)
    .background(PromptInputOverlayAnchorView(anchor: anchor).accessibilityHidden(true))
    .accessibilityLabel("Model")
    .accessibilityValue(configuration.accessibilityValue)
    #endif
  }

  #if os(iOS)
  private func present() {
    guard let source = anchor.view else { return }
    // The overlay's copy of the label is what rises out of this spot.
    isPresented = presenter.present(
      from: source,
      onForcedDismiss: { isPresented = false }
    ) { context in
      PromptInputModelPickerOverlay(
        configuration: configuration,
        sourceFrame: context.sourceFrame,
        controlForeground: controlForeground,
        controlBackground: controlBackground,
        onWillDismiss: {
          // Fades back in while the overlay's copy shrinks onto it and fades out.
          withAnimation(.smooth(duration: PromptInputModelPickerMetrics.dismissDuration)) {
            isPresented = false
          }
        },
        onDismissed: {
          presenter.dismiss()
        }
      )
      // Inside the forwarded environment, so it wins over the color scheme captured with it.
      .environment(\.colorScheme, context.colorScheme)
      .environment(\.self, environment)
    }
  }
  #endif
}

private extension PromptInputModelPickerConfiguration {
  var selectedModel: PromptInputModel? {
    models.first { $0.id == selection.wrappedValue.modelID }
  }

  var accessibilityValue: String {
    [selectedModel?.name, selection.wrappedValue.reasoningLevel].compactMap { $0 }.joined(separator: " ")
  }
}

/// The model in bold, then its reasoning level.
private struct PromptInputModelTitle: View {
  let model: PromptInputModel?
  let level: String?

  var body: some View {
    HStack(spacing: 4) {
      Text(model?.name ?? "")
        .bold()
        .foregroundStyle(.primary)
      if let level {
        Text(level)
          .foregroundStyle(.secondary)
      }
    }
    .lineLimit(1)
    .fixedSize()
  }
}

private extension PromptInputModel {
  /// The level at the same position on this model's scale, so switching models keeps the slider where it was.
  func closestLevel(to level: String?) -> String? {
    guard reasoningLevels.isEmpty == false else { return nil }
    if let level, reasoningLevels.contains(level) { return level }
    return reasoningLevels[reasoningLevels.count / 2]
  }
}

private extension PromptInputModelSelection {
  func switching(to model: PromptInputModel) -> PromptInputModelSelection {
    .init(modelID: model.id, reasoningLevel: model.closestLevel(to: reasoningLevel))
  }
}

// MARK: - Picker content

#if os(iOS)
/// A capsule track with one stop per level; the fill runs from the start to the thumb.
private struct PromptInputReasoningSlider: View {
  let levels: [String]
  @Binding var level: String?
  let fill: Color
  let thumb: Color
  /// Off, the glass dematerializes and the track's contents fade, so the pill can shrink away
  /// without leaving a shell of glass behind.
  var isVisible: Bool = true

  @State private var isPressed = false

  private let height: CGFloat = PromptInputModelPickerMetrics.sliderHeight
  private let inset: CGFloat = PromptInputModelPickerMetrics.sliderInset
  private var thumbSize: CGFloat { height - inset * 2 }

  var body: some View {
    GeometryReader { proxy in
      let width = proxy.size.width
      let index = selectedIndex
      let thumbCenter = stopCenter(index, width: width)

      ZStack(alignment: .leading) {
        Capsule()
          .fill(fill)
          .frame(width: thumbCenter + thumbSize / 2 - inset, height: thumbSize)
          .offset(x: inset)

        ForEach(levels.indices, id: \.self) { stop in
          Circle()
            .fill(stop <= index ? thumb.opacity(0.35) : Color.secondary.opacity(0.6))
            .frame(width: 6, height: 6)
            .position(x: stopCenter(stop, width: width), y: height / 2)
        }

        Circle()
          .fill(thumb)
          .frame(width: thumbSize, height: thumbSize)
          .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
          .position(x: thumbCenter, y: height / 2)
      }
      .opacity(isVisible ? 1 : 0)
      .frame(width: width, height: height)
      .contentShape(.capsule)
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            if isPressed == false {
              withAnimation(.spring(duration: 0.25, bounce: 0.4)) { isPressed = true }
            }
            select(nearestStop(to: value.location.x, width: width))
          }
          .onEnded { _ in
            withAnimation(.spring(duration: 0.35, bounce: 0.3)) { isPressed = false }
          }
      )
    }
    .frame(height: height)
    // Plain glass with a grow of our own: interactive glass's highlight lags the touch.
    .glassEffect(isVisible ? .regular : .identity, in: .capsule)
    .scaleEffect(isPressed ? 1.06 : 1)
    .sensoryFeedback(.selection, trigger: selectedIndex)
    .accessibilityElement()
    .accessibilityLabel("Reasoning")
    .accessibilityValue(level ?? "")
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: select(min(selectedIndex + 1, levels.count - 1))
      case .decrement: select(max(selectedIndex - 1, 0))
      @unknown default: break
      }
    }
  }

  private var selectedIndex: Int {
    level.flatMap { levels.firstIndex(of: $0) } ?? 0
  }

  private func stopCenter(_ stop: Int, width: CGFloat) -> CGFloat {
    let first = inset + thumbSize / 2
    guard levels.count > 1 else { return first }
    let step = (width - first * 2) / CGFloat(levels.count - 1)
    return first + step * CGFloat(stop)
  }

  private func nearestStop(to x: CGFloat, width: CGFloat) -> Int {
    let first = inset + thumbSize / 2
    guard levels.count > 1 else { return 0 }
    let step = (width - first * 2) / CGFloat(levels.count - 1)
    return min(max(Int(((x - first) / step).rounded()), 0), levels.count - 1)
  }

  private func select(_ stop: Int) {
    guard level != levels[stop] else { return }
    withAnimation(.snappy(duration: 0.2)) {
      level = levels[stop]
    }
  }
}

/// The other models, in a scrolling list; the selected one is checked.
private struct PromptInputModelList: View {
  let models: [PromptInputModel]
  let selectedID: String
  let onSelect: (PromptInputModel) -> Void

  private typealias Metrics = PromptInputModelPickerMetrics

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        ForEach(models) { model in
          let isSelected = model.id == selectedID
          Button {
            onSelect(model)
          } label: {
            HStack(spacing: 12) {
              Text(model.name)
                .fontWeight(isSelected ? .semibold : .regular)
                .lineLimit(1)
              Spacer(minLength: 0)
              Image(systemName: "checkmark")
                .font(.subheadline.weight(.semibold))
                .opacity(isSelected ? 1 : 0)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .frame(minHeight: Metrics.listRowHeight)
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
      }
      .padding(.vertical, Metrics.listPadding)
    }
    .scrollBounceBehavior(.basedOnSize)
    .scrollIndicators(.hidden)
  }
}
#endif

enum PromptInputModelPickerMetrics {
  #if os(macOS)
  static let labelFont: Font = .callout
  #else
  static let labelFont: Font = .footnote
  #endif
  static let titleFont: Font = .title3
  static let sliderHeight: CGFloat = 48
  static let sliderInset: CGFloat = 7
  static let sliderMaxWidth: CGFloat = 300
  static let sliderSideMargin: CGFloat = 48
  /// The slider sits this far below the label it grows out of.
  static let sliderDrop: CGFloat = 22
  static let titleToSlider: CGFloat = 14
  static let listRowHeight: CGFloat = 44
  static let listPadding: CGFloat = 6
  static let listWidth: CGFloat = 240
  static let listMaxRows: CGFloat = 5.5
  static let listToTitle: CGFloat = 10
  /// The blur is at full strength this far past the title and the slider, then eases off over the ramps.
  static let bandPadding: CGFloat = 10
  static let bandTopRamp: CGFloat = 110
  static let bandBottomRamp: CGFloat = 110
  static let presentDuration: TimeInterval = 0.4
  static let dismissDuration: TimeInterval = 0.35
}

// MARK: - macOS menu

#if os(macOS)
/// The models, the selected one checked, then the selected model's reasoning levels.
private struct PromptInputModelMenu: View {
  let configuration: PromptInputModelPickerConfiguration

  private var selection: Binding<PromptInputModelSelection> { configuration.selection }

  /// Switching models keeps the reasoning level at the same place on the new model's scale.
  private var modelID: Binding<String> {
    Binding(
      get: { selection.wrappedValue.modelID },
      set: { id in
        guard let model = configuration.models.first(where: { $0.id == id }) else { return }
        selection.wrappedValue = selection.wrappedValue.switching(to: model)
      }
    )
  }

  var body: some View {
    Picker("Model", selection: modelID) {
      ForEach(configuration.models) { model in
        Text(model.name).tag(model.id)
      }
    }
    .pickerStyle(.inline)
    .labelsHidden()

    if let levels = configuration.selectedModel?.reasoningLevels, levels.count > 1 {
      Picker("Reasoning", selection: selection.reasoningLevel) {
        ForEach(levels, id: \.self) { level in
          Text(level).tag(Optional(level))
        }
      }
      .pickerStyle(.inline)
    }
  }
}
#endif

// MARK: - iOS overlay

#if os(iOS)
/// The picker over the composer: a band of blur (over the keyboard too, while it's up), the model
/// label rising into a title, and the slider growing out of the label. The title opens the list of
/// models.
private struct PromptInputModelPickerOverlay: View {
  let configuration: PromptInputModelPickerConfiguration
  /// The label's frame in the overlay's coordinates.
  let sourceFrame: CGRect
  let controlForeground: Color
  let controlBackground: Color
  let onWillDismiss: () -> Void
  let onDismissed: () -> Void

  @State private var selection: PromptInputModelSelection
  @State private var isExpanded = false
  @State private var isDismissing = false
  @State private var isListShown = false
  @State private var titleSize: CGSize = .zero

  init(
    configuration: PromptInputModelPickerConfiguration,
    sourceFrame: CGRect,
    controlForeground: Color,
    controlBackground: Color,
    onWillDismiss: @escaping () -> Void,
    onDismissed: @escaping () -> Void
  ) {
    self.configuration = configuration
    self.sourceFrame = sourceFrame
    self.controlForeground = controlForeground
    self.controlBackground = controlBackground
    self.onWillDismiss = onWillDismiss
    self.onDismissed = onDismissed
    self._selection = State(initialValue: configuration.selection.wrappedValue)
  }

  private typealias Metrics = PromptInputModelPickerMetrics

  var body: some View {
    GeometryReader { proxy in
      let width = proxy.size.width
      let models = configuration.models
      let model = models.first { $0.id == selection.modelID }
      let levels = model?.reasoningLevels ?? []
      let showsSlider = levels.count > 1
      let canSwitch = models.count > 1

      let sliderWidth = min(width - Metrics.sliderSideMargin * 2, Metrics.sliderMaxWidth)
      let sliderCenter = CGPoint(x: width / 2, y: sourceFrame.midY + Metrics.sliderDrop)
      let titleHeight = max(titleSize.height, 24)
      let titleY = showsSlider
        ? sliderCenter.y - Metrics.sliderHeight / 2 - Metrics.titleToSlider - titleHeight / 2
        : sliderCenter.y
      // Collapsed, the title sits exactly on the label it grew out of.
      let titleCenter = isExpanded
        ? CGPoint(x: width / 2, y: titleY)
        : CGPoint(x: sourceFrame.midX, y: sourceFrame.midY)

      let contentTop = titleY - titleHeight / 2
      let contentBottom = showsSlider ? sliderCenter.y + Metrics.sliderHeight / 2 : titleY + titleHeight / 2
      let bandTop = contentTop - Metrics.bandPadding - Metrics.bandTopRamp
      let bandBottom = contentBottom + Metrics.bandPadding + Metrics.bandBottomRamp

      let listHeight = min(
        CGFloat(models.count), Metrics.listMaxRows
      ) * Metrics.listRowHeight + Metrics.listPadding * 2
      let listBottom = contentTop - Metrics.listToTitle

      ZStack(alignment: .topLeading) {
        // Anywhere outside the controls closes the list, or else the picker.
        PromptInputOverlayTapCatcher(onTap: backgroundTapped)

        PromptInputProgressiveBlur(
          topRamp: Metrics.bandTopRamp,
          bottomRamp: Metrics.bandBottomRamp,
          progress: isExpanded ? 1 : 0,
          duration: isDismissing ? Metrics.dismissDuration : Metrics.presentDuration
        )
        .frame(width: width, height: max(1, bandBottom - bandTop))
        .offset(y: bandTop)
        .allowsHitTesting(false)

        // Always in place and moved as one piece: inserting it hands the animation to the glass's
        // own transition, which grows the glass and its contents separately.
        let sliderShown = showsSlider && isExpanded
        PromptInputReasoningSlider(
          levels: levels.isEmpty ? [""] : levels,
          level: $selection.reasoningLevel,
          fill: controlBackground,
          thumb: controlForeground,
          isVisible: sliderShown
        )
        .frame(width: sliderWidth, height: Metrics.sliderHeight)
        // Collapsed, it's the label's width, on the label.
        .scaleEffect(sliderShown ? 1 : sourceFrame.width / sliderWidth)
        .offset(sliderShown ? .zero : CGSize(
          width: sourceFrame.midX - sliderCenter.x,
          height: sourceFrame.midY - sliderCenter.y
        ))
        .allowsHitTesting(sliderShown)
        .accessibilityHidden(sliderShown == false)
        .position(sliderCenter)

        title(model: model, canSwitch: canSwitch)
          .position(titleCenter)

        if isListShown {
          PromptInputModelList(models: models, selectedID: selection.modelID) { picked in
            withAnimation(.smooth(duration: 0.3)) {
              if picked.id != selection.modelID {
                selection = selection.switching(to: picked)
              }
              isListShown = false
            }
          }
          .frame(width: Metrics.listWidth, height: listHeight)
          .glassEffect(.regular, in: .rect(cornerRadius: 22))
          .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
          .position(x: width / 2, y: listBottom - listHeight / 2)
        }
      }
    }
    .ignoresSafeArea()
    .accessibilityAction(.escape, dismiss)
    .onAppear {
      withAnimation(.smooth(duration: Metrics.presentDuration)) {
        isExpanded = true
      }
    }
    .onChange(of: selection) { _, newValue in
      configuration.selection.wrappedValue = newValue
    }
  }

  /// The model and level, grown from the label's size to a title, with the accessory that opens the
  /// list hanging off its trailing edge so the text itself lines up with the label.
  private func title(model: PromptInputModel?, canSwitch: Bool) -> some View {
    let accessoryWidth: CGFloat = 22
    return Button {
      withAnimation(.smooth(duration: 0.3)) {
        isListShown.toggle()
      }
    } label: {
      PromptInputModelTitle(model: model, level: selection.reasoningLevel)
        .font(Metrics.titleFont)
        .overlay(alignment: .trailing) {
          if canSwitch {
            Image(systemName: "chevron.up.chevron.down")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.secondary)
              .frame(width: accessoryWidth)
              .offset(x: accessoryWidth + 4)
              .opacity(isExpanded ? 1 : 0)
          }
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { titleSize = $0 }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .disabled(canSwitch == false)
    .scaleEffect(isExpanded ? 1 : labelToTitleScale)
    // Centered with the accessory as part of it once expanded.
    .offset(x: isExpanded && canSwitch ? -(accessoryWidth + 4) / 2 : 0)
    .opacity(isDismissing ? 0 : 1)
    .accessibilityLabel("Model")
    .accessibilityValue(model?.name ?? "")
    .accessibilityHint(canSwitch ? "Shows the other models" : "")
  }

  /// The label's font over the title's, so the title starts at the label's size.
  private var labelToTitleScale: CGFloat {
    UIFont.preferredFont(forTextStyle: .footnote).pointSize / UIFont.preferredFont(forTextStyle: .title3).pointSize
  }

  private func backgroundTapped() {
    if isListShown {
      withAnimation(.smooth(duration: 0.3)) {
        isListShown = false
      }
    } else {
      dismiss()
    }
  }

  private func dismiss() {
    guard isExpanded, isDismissing == false else { return }
    onWillDismiss()
    withAnimation(.smooth(duration: Metrics.dismissDuration)) {
      isDismissing = true
      isExpanded = false
      isListShown = false
    } completion: {
      onDismissed()
    }
  }
}
#endif
