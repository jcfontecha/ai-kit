import PhotosUI
import SwiftUI

#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

/// A `+` menu item that picks photos and hands them back as images.
///
/// On iOS the menu turns into a photo panel over the keyboard; the back button returns to the menu,
/// and the photos picked are delivered when the panel closes. Elsewhere it opens the system picker.
/// `onPickItems` hands over the picker's own items instead, for a host that keeps the photos' files.
/// With `confirms`, the panel has an Attach button that delivers them, and every other way out of it
/// drops them. The picker's items can be clips too (`matching`), and name themselves in the photo library.
public struct PromptInputPhotosButton: View {
  let title: String
  let systemImage: String
  let customImage: Image?
  let maxSelectionCount: Int
  let confirms: Bool
  private var kinds = PHPickerFilter.images
  private let pick: PromptInputPhotosPick

  @Environment(\.promptInputAddMenuActions) private var menuActions
  @State private var fallbackSelection: [PhotosPickerItem] = []

  public init(
    _ title: String = "Photos",
    systemImage: String = "photo.on.rectangle",
    maxSelectionCount: Int = 10,
    confirms: Bool = false,
    onPick: @escaping ([PlatformImage]) -> Void
  ) {
    self.title = title
    self.systemImage = systemImage
    self.customImage = nil
    self.maxSelectionCount = maxSelectionCount
    self.confirms = confirms
    self.pick = .images(onPick)
  }

  public init(
    _ title: String = "Photos",
    image: Image,
    maxSelectionCount: Int = 10,
    confirms: Bool = false,
    onPick: @escaping ([PlatformImage]) -> Void
  ) {
    self.title = title
    self.systemImage = "photo.on.rectangle"
    self.customImage = image
    self.maxSelectionCount = maxSelectionCount
    self.confirms = confirms
    self.pick = .images(onPick)
  }

  #if !os(macOS)
  public init(
    _ title: String = "Photos",
    systemImage: String = "photo.on.rectangle",
    maxSelectionCount: Int = 10,
    matching kinds: PHPickerFilter = .images,
    confirms: Bool = false,
    onPickItems: @escaping ([PhotosPickerItem]) -> Void
  ) {
    self.title = title
    self.systemImage = systemImage
    self.customImage = nil
    self.maxSelectionCount = maxSelectionCount
    self.kinds = kinds
    self.confirms = confirms
    self.pick = .items(onPickItems)
  }
  #endif

  private var label: some View {
    Label {
      Text(title)
    } icon: {
      if let customImage {
        customImage
      } else {
        Image(systemName: systemImage)
      }
    }
  }

  public var body: some View {
    #if os(macOS)
    Button(action: openPanel) { label }
    #else
    if let menuActions {
      Button {
        menuActions.showPhotos(.init(maxSelectionCount: maxSelectionCount, kinds: kinds, confirms: confirms, pick: pick))
      } label: {
        label
      }
    } else {
      PhotosPicker(
        selection: $fallbackSelection,
        maxSelectionCount: maxSelectionCount,
        selectionBehavior: .ordered,
        matching: kinds,
        preferredItemEncoding: pick.encoding,
        photoLibrary: .shared()
      ) {
        Label {
          Text(title)
        } icon: {
          if let customImage {
            customImage
          } else {
            Image(systemName: systemImage)
          }
        }
      }
      .onChange(of: fallbackSelection) { _, items in
        guard items.isEmpty == false else { return }
        fallbackSelection = []
        pick.deliver(items)
      }
    }
    #endif
  }

  #if os(macOS)
  private func openPanel() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    panel.allowsMultipleSelection = maxSelectionCount > 1
    panel.canChooseDirectories = false
    guard panel.runModal() == .OK else { return }
    let images = panel.urls.prefix(maxSelectionCount).compactMap { NSImage(contentsOf: $0) }
    if images.isEmpty == false, case .images(let onPick) = pick { onPick(Array(images)) }
  }
  #endif
}

struct PromptInputPhotosRequest {
  var maxSelectionCount: Int
  var kinds: PHPickerFilter
  var confirms: Bool
  var pick: PromptInputPhotosPick
}

/// How the picked photos are handed back.
enum PromptInputPhotosPick {
  case images(([PlatformImage]) -> Void)
  case items(([PhotosPickerItem]) -> Void)

  /// A host that reads the items gets each photo's file as it is in the library, not one made for sharing.
  var encoding: PhotosPickerItem.EncodingDisambiguationPolicy {
    if case .items = self { .current } else { .automatic }
  }

  @MainActor
  func deliver(_ picked: [PhotosPickerItem]) {
    switch self {
    case .images(let onPick): PromptInputPhotoLoader.deliver(picked, to: onPick)
    case .items(let onPick): onPick(picked)
    }
  }
}

/// What the `+` menu's items can ask of the menu they're in.
struct PromptInputAddMenuActions {
  var showPhotos: (PromptInputPhotosRequest) -> Void
}

private struct PromptInputAddMenuActionsKey: EnvironmentKey {
  static var defaultValue: PromptInputAddMenuActions? { nil }
}

extension EnvironmentValues {
  var promptInputAddMenuActions: PromptInputAddMenuActions? {
    get { self[PromptInputAddMenuActionsKey.self] }
    set { self[PromptInputAddMenuActionsKey.self] = newValue }
  }
}

@MainActor
enum PromptInputPhotoLoader {
  /// Loads the picked photos off the picker's items and hands back the ones that decode, in order.
  static func deliver(_ items: [PhotosPickerItem], to onPick: @escaping ([PlatformImage]) -> Void) {
    Task { @MainActor in
      var images: [PlatformImage] = []
      for item in items {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = PlatformImage(data: data) else { continue }
        images.append(image)
      }
      if images.isEmpty == false { onPick(images) }
    }
  }
}

// MARK: - `+` button

/// The composer's `+`. With a menu it opens it; without one it's a dimmed placeholder.
struct PromptInputAddButton: View {
  let menu: AnyView?

  /// Dims `+` when there's no menu for it to open.
  static let unavailableOpacity = 0.45

  @Environment(\.chatTheme) private var chatTheme

  #if os(iOS)
  /// Handed on to the menu, which is drawn outside this view's hierarchy.
  @Environment(\.self) private var environment
  @State private var presenter = PromptInputOverlayPresenter()
  @State private var anchor = PromptInputOverlayAnchor()
  #endif

  var body: some View {
    let icon = Image(systemName: "plus")
      .font(.system(size: chatTheme.composer.metrics.glyphSize, weight: .regular))
      .foregroundStyle(.primary)
      .frame(width: chatTheme.composer.metrics.controlSize, height: chatTheme.composer.metrics.controlSize)
      .contentShape(.circle)

    if let menu {
      #if os(iOS)
      Button(action: present) { icon }
        .buttonStyle(.plain)
        .background(PromptInputOverlayAnchorView(anchor: anchor).accessibilityHidden(true))
        .accessibilityLabel("Add")
      #else
      Menu {
        menu
      } label: {
        icon
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .menuOrder(.fixed)
      .promptInputHoverHighlight()
      .accessibilityLabel("Add")
      #endif
    } else {
      icon
        .opacity(Self.unavailableOpacity)
        .accessibilityLabel("Add")
        .accessibilityAddTraits(.isButton)
    }
  }

  #if os(iOS)
  private func present() {
    guard let menu, let source = anchor.view else { return }
    _ = presenter.present(from: source, onForcedDismiss: {}) { context in
      PromptInputAddMenuOverlay(menu: menu, context: context) {
        presenter.dismiss()
      }
      // Inside the forwarded environment, so it wins over the color scheme captured with it.
      .environment(\.colorScheme, context.colorScheme)
      .environment(\.self, environment)
    }
  }
  #endif
}

// MARK: - iOS menu

#if os(iOS)
private enum PromptInputAddMenuMetrics {
  static let width: CGFloat = 278
  static let padding: CGFloat = 10
  static let cornerRadius: CGFloat = 34
  static let rowHeight: CGFloat = 60
  static let iconCircle: CGFloat = 40
  static let screenMargin: CGFloat = 12
  /// How far the menu's bottom edge sits below the `+` — over the keyboard's top row, like a sheet of
  /// glass laid on it.
  static let dropBelowSource: CGFloat = 88
  static let photosInset: CGFloat = 6
  static let photosHeightFraction: CGFloat = 0.6
}

/// The `+` menu: a glass panel that grows out of the `+` over the composer and the keyboard. Picking
/// an item dissolves it; Photos turns it into the photo panel.
private struct PromptInputAddMenuOverlay: View {
  let menu: AnyView
  let context: PromptInputOverlayContext
  let onDismissed: () -> Void

  private enum Page { case menu, photos }
  private enum Exit { case collapse, dissolve }
  private typealias Metrics = PromptInputAddMenuMetrics

  @State private var page: Page = .menu
  @State private var isShown = false
  @State private var isClosing = false
  @State private var exit: Exit = .collapse
  @State private var menuHeight: CGFloat = 0
  @State private var photosRequest: PromptInputPhotosRequest?
  @State private var photoSelection: [PhotosPickerItem] = []

  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      ZStack(alignment: .topLeading) {
        PromptInputOverlayTapCatcher { close(.collapse) }

        menuPanel(in: size)

        if page == .photos, isShown, let photosRequest {
          photosPanel(photosRequest, in: size)
            // Slides, never fades: a half-transparent panel shows the keys through the picker's loading state.
            .transition(.offset(y: size.height * Metrics.photosHeightFraction + 40))
        }
      }
    }
    .ignoresSafeArea()
    .accessibilityAction(.escape) { close(.collapse) }
    .onAppear {
      withAnimation(.spring(duration: 0.4, bounce: 0.2)) {
        isShown = true
      }
    }
  }

  // MARK: Menu

  private func menuPanel(in size: CGSize) -> some View {
    let source = context.sourceFrame
    let width = min(Metrics.width, size.width - Metrics.screenMargin * 2)
    let x = min(max(Metrics.screenMargin, source.minX - 6), size.width - width - Metrics.screenMargin)
    let bottom = min(source.midY + Metrics.dropBelowSource, size.height - Metrics.screenMargin - 20)
    // Grows from, and collapses back into, the `+`.
    let anchor = UnitPoint(
      x: (source.midX - x) / width,
      y: menuHeight > 0 ? 1 - (bottom - source.midY) / menuHeight : 0.75
    )
    let visible = isShown && page == .menu
    let dissolved = page == .photos || (isShown == false && exit == .dissolve)

    return VStack(spacing: 0) {
      menu
    }
    // After the item's own action, so Photos can turn the page instead of closing.
    .buttonStyle(PromptInputMenuButtonStyle {
      if page == .menu { close(.dissolve) }
    })
    .environment(\.promptInputAddMenuActions, PromptInputAddMenuActions(showPhotos: showPhotos))
    // Any larger, a title no longer fits beside its symbol.
    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    .padding(Metrics.padding)
    .frame(width: width)
    .glassEffect(.regular, in: .rect(cornerRadius: Metrics.cornerRadius))
    .onGeometryChange(for: CGFloat.self, of: \.size.height) { menuHeight = $0 }
    .scaleEffect(visible ? 1 : (dissolved ? 1.12 : 0.3), anchor: anchor)
    .blur(radius: visible ? 0 : (dissolved ? 14 : 4))
    .opacity(visible ? 1 : 0)
    .allowsHitTesting(visible)
    .accessibilityHidden(visible == false)
    .padding(.leading, x)
    .frame(width: size.width, height: bottom, alignment: .bottomLeading)
  }

  // MARK: Photos

  private func photosPanel(_ request: PromptInputPhotosRequest, in size: CGSize) -> some View {
    let inset = Metrics.photosInset
    let height = min(size.height * Metrics.photosHeightFraction, size.height - 120)
    return PromptInputPhotosPanel(
      selection: $photoSelection,
      maxSelectionCount: request.maxSelectionCount,
      kinds: request.kinds,
      encoding: request.pick.encoding,
      onBack: backToMenu,
      onAttach: request.confirms ? { deliverPhotos(); close(.dissolve) } : nil
    )
    .frame(width: size.width - inset * 2, height: height)
    .position(x: size.width / 2, y: size.height - inset - height / 2)
  }

  private func showPhotos(_ request: PromptInputPhotosRequest) {
    photosRequest = request
    withAnimation(.smooth(duration: 0.4)) {
      page = .photos
    }
  }

  private func backToMenu() {
    leavePhotos()
    withAnimation(.spring(duration: 0.4, bounce: 0.15)) {
      page = .menu
    }
  }

  private func leavePhotos() {
    if photosRequest?.confirms == true { photoSelection = [] } else { deliverPhotos() }
  }

  private func deliverPhotos() {
    guard let photosRequest, photoSelection.isEmpty == false else { return }
    photosRequest.pick.deliver(photoSelection)
    photoSelection = []
  }

  // MARK: Closing

  private func close(_ style: Exit) {
    guard isClosing == false else { return }
    isClosing = true
    if page == .photos { leavePhotos() }
    exit = style
    withAnimation(.smooth(duration: style == .collapse ? 0.3 : 0.35)) {
      isShown = false
    } completion: {
      onDismissed()
    }
  }
}

/// The system's photo grid, inline in a panel with a back button to the menu, and one that attaches
/// what is picked when the host asked for it.
private struct PromptInputPhotosPanel: View {
  @Binding var selection: [PhotosPickerItem]
  let maxSelectionCount: Int
  let kinds: PHPickerFilter
  let encoding: PhotosPickerItem.EncodingDisambiguationPolicy
  let onBack: () -> Void
  let onAttach: (() -> Void)?

  @Environment(\.chatTheme) private var chatTheme

  var body: some View {
    PhotosPicker(
      selection: $selection,
      maxSelectionCount: maxSelectionCount,
      selectionBehavior: .continuousAndOrdered,
      matching: kinds,
      preferredItemEncoding: encoding,
      photoLibrary: .shared()
    ) {
      Text("Photos")
    }
    .photosPickerStyle(.inline)
    .photosPickerDisabledCapabilities(.selectionActions)
    .photosPickerAccessoryVisibility(.hidden, edges: .all)
    .overlay(alignment: .bottom) {
      HStack {
        Button(action: onBack) {
          Image(systemName: "chevron.left")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Back")
        Spacer()
        if let onAttach { attachButton(onAttach) }
      }
      .padding(14)
      .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
    .background(Color(uiColor: .systemBackground))
    .clipShape(ConcentricRectangle(corners: .concentric(minimum: 28), isUniform: true))
    .shadow(color: .black.opacity(0.15), radius: 24, y: -2)
  }

  /// "Attach", then "Attach 3", in the send button's colors.
  private func attachButton(_ attach: @escaping () -> Void) -> some View {
    let isEnabled = selection.isEmpty == false
    let colors = chatTheme.composer.sendButton
    return Button(action: attach) {
      Text(isEnabled ? "Attach \(selection.count)" : "Attach")
        .font(.body.weight(.semibold))
        .monospacedDigit()
        .contentTransition(.numericText(value: Double(selection.count)))
        .lineLimit(1)
        .foregroundStyle(isEnabled ? AnyShapeStyle(colors?.foreground ?? Color(uiColor: .systemBackground)) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 20)
        .frame(minHeight: 44)
        .contentShape(.capsule)
    }
    .buttonStyle(.plain)
    .glassEffect(isEnabled ? .regular.tint(colors?.background ?? Color(uiColor: .label)).interactive() : .regular, in: .capsule)
    .disabled(isEnabled == false)
    .animation(.snappy(duration: 0.2), value: selection.count)
    .accessibilityLabel(isEnabled ? "Attach \(selection.count) \(selection.count == 1 ? "photo" : "photos")" : "Attach")
  }
}

/// Runs the item's action, then tells the menu, however the item was activated (touch, VoiceOver,
/// a hardware keyboard).
private struct PromptInputMenuButtonStyle: PrimitiveButtonStyle {
  let onTriggered: () -> Void

  func makeBody(configuration: Configuration) -> some View {
    Button(role: configuration.role) {
      configuration.trigger()
      onTriggered()
    } label: {
      configuration.label
    }
    .buttonStyle(PromptInputMenuRowStyle())
  }
}

/// A full-width row: the symbol in a tinted circle, then the title.
private struct PromptInputMenuRowStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    PromptInputMenuRow(configuration: configuration)
  }
}

private struct PromptInputMenuRow: View {
  let configuration: ButtonStyleConfiguration

  @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 18
  @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = PromptInputAddMenuMetrics.rowHeight
  @ScaledMetric(relativeTo: .body) private var iconCircle: CGFloat = PromptInputAddMenuMetrics.iconCircle

  var body: some View {
    configuration.label
      .labelStyle(PromptInputMenuLabelStyle(titleSize: titleSize, iconCircle: iconCircle))
      .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
      .background {
        RoundedRectangle(cornerRadius: (PromptInputAddMenuMetrics.cornerRadius - PromptInputAddMenuMetrics.padding))
          .fill(Color(uiColor: .quaternarySystemFill).opacity(configuration.isPressed ? 1 : 0))
      }
      .contentShape(.rect)
  }
}

private struct PromptInputMenuLabelStyle: LabelStyle {
  let titleSize: CGFloat
  let iconCircle: CGFloat

  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 14) {
      configuration.icon
        .font(.system(size: titleSize * 0.9))
        .frame(width: iconCircle, height: iconCircle)
        // A fixed fill: glass re-blends hierarchical styles like `.primary.opacity(_:)` with what's
        // behind it every frame, and a faint fill flickers in and out.
        .background(Circle().fill(Color(uiColor: .tertiarySystemFill)))
      configuration.title
        .font(.system(size: titleSize))
        .lineLimit(1)
    }
  }
}
#endif
