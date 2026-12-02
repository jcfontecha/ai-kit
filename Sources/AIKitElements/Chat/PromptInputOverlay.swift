#if os(iOS)
import SwiftUI
import UIKit

/// Where an overlay's content is laid out: the frame of the control it grew out of and, when the
/// keyboard is up, the keyboard's frame, both in the overlay's coordinates.
struct PromptInputOverlayContext {
  var sourceFrame: CGRect
  var keyboardFrame: CGRect?
  /// The control's appearance now. A captured SwiftUI environment can lag a system change.
  var colorScheme: ColorScheme
}

/// Holds the UIKit view behind a control, so an overlay can find the control's window, scene and
/// on-screen frame. Inside a sheet, SwiftUI's `.global` space is the sheet's, not the screen's.
@MainActor
final class PromptInputOverlayAnchor {
  weak var view: PromptInputOverlayAnchorUIView?
}

/// Reports leaving its window, so an overlay doesn't outlive the control it came from.
final class PromptInputOverlayAnchorUIView: UIView {
  var onDetached: (() -> Void)?

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil { onDetached?() }
  }
}

struct PromptInputOverlayAnchorView: UIViewRepresentable {
  let anchor: PromptInputOverlayAnchor

  func makeUIView(context: Context) -> PromptInputOverlayAnchorUIView {
    let view = PromptInputOverlayAnchorUIView()
    view.isUserInteractionEnabled = false
    anchor.view = view
    return view
  }

  func updateUIView(_ uiView: PromptInputOverlayAnchorUIView, context: Context) {
    anchor.view = uiView
  }
}

/// Shows the composer's overlays (the `+` menu, the photo panel, the model picker) above the app
/// without taking first responder, so the keyboard stays up underneath.
///
/// The system keyboard draws above every window an app creates, at any level. UIKit hosts it in its
/// own window in a separate scene, which is the one place an app's views can draw over the keys.
/// While the keyboard is up the overlay goes into that window; otherwise into a window of its own.
///
/// The overlay closes itself, without animating, when what it was laid out against goes away: the
/// keyboard it sits on hides, its control leaves the screen, or the screen changes size.
@MainActor
final class PromptInputOverlayPresenter: NSObject {
  private var window: UIWindow?
  private var host: PromptInputOverlayHostingController?
  private weak var source: PromptInputOverlayAnchorUIView?
  private weak var sourceWindow: UIWindow?
  private var sourceWindowWasHiddenFromAccessibility = false
  private var onForcedDismiss: (() -> Void)?

  /// Shows `content` over `source`'s screen. Returns whether it is now showing. `onForcedDismiss`
  /// runs if the overlay has to close on its own.
  func present(
    from source: PromptInputOverlayAnchorUIView,
    onForcedDismiss: @escaping () -> Void,
    content: (PromptInputOverlayContext) -> some View
  ) -> Bool {
    guard host == nil, let sourceWindow = source.window, let scene = sourceWindow.windowScene else {
      return false
    }
    let style: UIUserInterfaceStyle = source.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    let sourceOnScreen = source.convert(source.bounds, to: sourceWindow.screen.coordinateSpace)

    let container: UIWindow
    let ownWindow: UIWindow?
    if let keyboardWindow = PromptInputKeyboardHost.window(over: sourceWindow) {
      container = keyboardWindow
      ownWindow = nil
    } else {
      let window = UIWindow(windowScene: scene)
      window.windowLevel = .alert + 1
      window.backgroundColor = .clear
      window.overrideUserInterfaceStyle = style
      container = window
      ownWindow = window
    }

    let space = container.screen.coordinateSpace
    let context = PromptInputOverlayContext(
      sourceFrame: container.convert(sourceOnScreen, from: space),
      keyboardFrame: ownWindow == nil
        ? PromptInputKeyboardHost.keyboardScreenFrame.map { container.convert($0, from: space) }
        : nil,
      colorScheme: style == .dark ? .dark : .light
    )

    let host = PromptInputOverlayHostingController(rootView: AnyView(content(context)))
    host.view.backgroundColor = .clear
    host.overrideUserInterfaceStyle = style
    host.view.accessibilityViewIsModal = true
    host.onResize = { [weak self] in self?.forceDismiss() }

    if let ownWindow {
      ownWindow.rootViewController = host
      ownWindow.isHidden = false
    } else {
      host.view.frame = container.bounds
      host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      container.addSubview(host.view)
      let center = NotificationCenter.default
      center.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
      center.addObserver(self, selector: #selector(keepAboveKeyboard), name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
    }

    self.window = ownWindow
    self.host = host
    self.source = source
    self.onForcedDismiss = onForcedDismiss
    source.onDetached = { [weak self] in self?.forceDismiss() }

    // The overlay is in another window, so `accessibilityViewIsModal` alone doesn't stop VoiceOver
    // reaching the app behind it.
    self.sourceWindow = sourceWindow
    sourceWindowWasHiddenFromAccessibility = sourceWindow.accessibilityElementsHidden
    sourceWindow.accessibilityElementsHidden = true
    UIAccessibility.post(notification: .screenChanged, argument: host.view)
    return true
  }

  func dismiss() {
    guard let host else { return }
    NotificationCenter.default.removeObserver(self)
    if let window {
      window.isHidden = true
    } else {
      host.view.removeFromSuperview()
    }
    sourceWindow?.accessibilityElementsHidden = sourceWindowWasHiddenFromAccessibility
    source?.onDetached = nil
    UIAccessibility.post(notification: .screenChanged, argument: source)
    window = nil
    self.host = nil
    sourceWindow = nil
    onForcedDismiss = nil
  }

  private func forceDismiss() {
    guard host != nil else { return }
    let onForcedDismiss = onForcedDismiss
    dismiss()
    onForcedDismiss?()
  }

  /// The keyboard's window goes with the keyboard, and the overlay with it.
  @objc private func keyboardWillHide() {
    forceDismiss()
  }

  /// The keyboard can add its own views over ours when it lays itself out again.
  @objc private func keepAboveKeyboard() {
    guard window == nil, let view = host?.view, let container = view.superview,
          container.subviews.last !== view else { return }
    container.addSubview(view)
  }
}

/// Reports a change of size after the first layout: the overlay was laid out for the old one.
final class PromptInputOverlayHostingController: UIHostingController<AnyView> {
  var onResize: (() -> Void)?
  private var laidOutSize: CGSize?

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let size = view.bounds.size
    guard size != .zero else { return }
    if let laidOutSize, laidOutSize != size {
      // Not from inside layout: dismissing removes this view.
      Task { @MainActor [weak self] in self?.onResize?() }
    } else {
      laidOutSize = size
    }
  }
}

/// Tracks the window UIKit hosts the keyboard in and where the keyboard is.
///
/// That window isn't listed in any scene the app can enumerate; it only announces itself when it
/// becomes visible, so tracking has to start before the first keyboard shows — the composer's text
/// view starts it when it's created. The class name is undocumented: if it changes, or the window
/// was missed, overlays fall back to a window of their own and leave the keyboard uncovered.
@MainActor
final class PromptInputKeyboardHost: NSObject {
  private static let shared = PromptInputKeyboardHost()
  private static var isTracking = false
  private static weak var keyboardWindow: UIWindow?
  /// The keyboard's frame in screen coordinates while it's on screen.
  private(set) static var keyboardScreenFrame: CGRect?

  static func startTracking() {
    guard isTracking == false else { return }
    isTracking = true
    let center = NotificationCenter.default
    center.addObserver(shared, selector: #selector(windowDidBecomeVisible), name: UIWindow.didBecomeVisibleNotification, object: nil)
    center.addObserver(shared, selector: #selector(keyboardWillChangeFrame), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    center.addObserver(shared, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
  }

  @objc private func windowDidBecomeVisible(_ note: Notification) {
    guard let window = note.object as? UIWindow,
          String(describing: type(of: window)).contains("RemoteKeyboardWindow") else { return }
    Self.keyboardWindow = window
  }

  @objc private func keyboardWillChangeFrame(_ note: Notification) {
    guard (note.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool) != false else { return }
    let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
    Self.keyboardScreenFrame = frame.flatMap { $0.height > 0 ? $0 : nil }
  }

  @objc private func keyboardWillHide(_ note: Notification) {
    Self.keyboardScreenFrame = nil
  }

  /// The keyboard's window, when the keyboard is up on the full-screen `window`'s screen. Anything
  /// short of that (a windowed iPad app, an external display) gets nil and an overlay window instead.
  static func window(over window: UIWindow) -> UIWindow? {
    guard let keyboardWindow, keyboardWindow.isHidden == false,
          let keyboard = keyboardScreenFrame else { return nil }
    let screenBounds = window.screen.bounds
    guard keyboard.intersects(screenBounds), keyboard.minY < screenBounds.maxY,
          window.frame.size == screenBounds.size,
          keyboardWindow.bounds.size == screenBounds.size else { return nil }
    return keyboardWindow
  }
}
#endif

#if os(iOS)
/// A clear layer that reports taps. The keyboard's window lets touches on bare SwiftUI content fall
/// through to the app, so an overlay's tap-outside-to-close needs a real view to land on.
struct PromptInputOverlayTapCatcher: UIViewRepresentable {
  let onTap: () -> Void

  func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    // Not fully clear: the system only routes touches to the keyboard's window where it draws something.
    view.backgroundColor = UIColor.black.withAlphaComponent(0.002)
    view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped)))
    return view
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    context.coordinator.onTap = onTap
  }

  final class Coordinator: NSObject {
    var onTap: () -> Void
    init(onTap: @escaping () -> Void) { self.onTap = onTap }
    @objc func tapped() { onTap() }
  }
}
#endif
