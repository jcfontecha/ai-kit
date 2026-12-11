#if os(iOS)
import SwiftUI
import UIKit

/// A band of blur that's strongest in the middle and eases off toward its top and bottom edges,
/// instead of a uniform blur fading out.
///
/// UIKit has no public variable-radius blur. The band is built from slices of the system material
/// at rising strengths, each masked to where the band is at least that strong, so neighboring
/// strengths blend into one another.
struct PromptInputProgressiveBlur: UIViewRepresentable {
  /// How far the blur takes to reach full strength from the top and bottom edges, in points.
  var topRamp: CGFloat
  var bottomRamp: CGFloat
  /// 0 shows nothing; 1 shows the band at full strength. A change inside an animation eases over
  /// `duration`: SwiftUI doesn't interpolate a UIKit view's inputs, so the view animates itself.
  var progress: CGFloat
  var duration: TimeInterval
  /// The strongest slice's share of the material, so the blur stays see-through.
  var strength: CGFloat = 0.35
  /// Slices of rising strength. One gives an even blur, for a band with no ramps.
  var steps: Int = 10

  func makeUIView(context: Context) -> PromptInputProgressiveBlurView {
    PromptInputProgressiveBlurView(steps: steps, strength: strength)
  }

  func updateUIView(_ view: PromptInputProgressiveBlurView, context: Context) {
    view.ramps = (topRamp, bottomRamp)
    view.strength = strength
    view.setProgress(progress, duration: context.transaction.animation == nil ? 0 : duration)
  }

  static func dismantleUIView(_ view: PromptInputProgressiveBlurView, coordinator: ()) {
    view.stop()
  }
}

final class PromptInputProgressiveBlurView: UIView {
  private let steps: Int
  private var peak: CGFloat

  var strength: CGFloat {
    get { peak }
    set {
      guard newValue != peak else { return }
      peak = newValue
      applyProgress()
    }
  }

  private struct Slice {
    let view: UIVisualEffectView
    let mask: GradientView
    let animator: UIViewPropertyAnimator
  }

  private final class GradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    var gradient: CAGradientLayer { layer as! CAGradientLayer }
  }

  private var slices: [Slice] = []

  var ramps: (top: CGFloat, bottom: CGFloat) = (0, 0) {
    didSet {
      if ramps != oldValue { setNeedsLayout() }
    }
  }

  private var progress: CGFloat = 0
  private var target: CGFloat = 0
  private var start: (progress: CGFloat, time: CFTimeInterval, duration: TimeInterval)?
  private var displayLink: CADisplayLink?

  func setProgress(_ newValue: CGFloat, duration: TimeInterval) {
    guard newValue != target else { return }
    target = newValue
    guard duration > 0 else {
      displayLink?.invalidate()
      displayLink = nil
      progress = newValue
      applyProgress()
      return
    }
    start = (progress, CACurrentMediaTime(), duration)
    if displayLink == nil {
      let link = CADisplayLink(target: self, selector: #selector(step))
      link.add(to: .main, forMode: .common)
      displayLink = link
    }
  }

  @objc private func step(_ link: CADisplayLink) {
    guard let start else { return }
    let t = min(max((link.targetTimestamp - start.time) / start.duration, 0), 1)
    // Ease out, like SwiftUI's smooth spring that moves the controls alongside.
    let eased = 1 - pow(1 - t, 3)
    progress = start.progress + (target - start.progress) * eased
    applyProgress()
    if t >= 1 {
      link.invalidate()
      displayLink = nil
      self.start = nil
    }
  }

  init(steps: Int, strength: CGFloat) {
    self.steps = max(steps, 1)
    self.peak = strength
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    for _ in 0..<self.steps {
      let view = UIVisualEffectView(effect: nil)
      view.frame = bounds
      view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      // A paused animator from no effect to the material: its fraction sets the blur's strength.
      let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) {
        view.effect = UIBlurEffect(style: .systemUltraThinMaterial)
      }
      animator.pausesOnCompletion = true
      let mask = GradientView()
      mask.gradient.colors = [UIColor.clear, .black, .black, .clear].map(\.cgColor)
      view.mask = mask
      addSubview(view)
      slices.append(Slice(view: view, mask: mask, animator: animator))
    }
    applyProgress()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layoutSubviews() {
    super.layoutSubviews()
    let height = max(bounds.height, 1)
    let top = min(ramps.top / height, 0.5)
    let bottom = min(ramps.bottom / height, 0.5)
    let steps = CGFloat(self.steps)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (index, slice) in slices.enumerated() {
      // Slice k is fully in where the band's strength has reached k/steps, and fades in over the
      // step below it, so it blends with its neighbor instead of starting at an edge.
      let k = CGFloat(index + 1)
      slice.mask.frame = bounds
      slice.mask.gradient.locations = [
        top * (k - 1) / steps,
        top * k / steps,
        1 - bottom * k / steps,
        1 - bottom * (k - 1) / steps,
      ].map { NSNumber(value: Double($0)) }
    }
    CATransaction.commit()
  }

  private func applyProgress() {
    let steps = CGFloat(self.steps)
    // Even a weak blur reads as strong, so the strength follows the square of the progress: a
    // straight ramp looks like the blur snapping in and out.
    let strength = pow(min(max(progress, 0), 1), 2)
    for (index, slice) in slices.enumerated() {
      let fraction = peak * CGFloat(index + 1) / steps * strength
      slice.animator.fractionComplete = fraction
      // Paused at 0, the effect's animation draws its end, the full material, not its start.
      slice.view.isHidden = fraction == 0
    }
  }

  /// Paused animators have to be stopped before they go away, and the display link holds this view.
  func stop() {
    displayLink?.invalidate()
    displayLink = nil
    for slice in slices where slice.animator.state != .stopped {
      slice.animator.stopAnimation(true)
    }
  }
}
#endif
