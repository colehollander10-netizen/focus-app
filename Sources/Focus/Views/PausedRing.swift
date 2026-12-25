#if canImport(AppKit)
import AppKit
import SwiftUI

/// The pill's progress ring while paused, slowly fading between full and 35% opacity.
///
/// Core Animation runs the fade in the render server. The same fade driven by SwiftUI redraws the pill's view
/// tree on every frame, for as long as the timer stays paused.
struct PausedRing: View, Animatable {
    var progress: Double
    var color: Color

    /// Lets SwiftUI spring the ring to a new length when time is added or removed while paused.
    /// SwiftUI ignores this on a representable, so it lives on a view around one.
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View { FadingRing(progress: progress, color: color) }
}

private struct FadingRing: NSViewRepresentable {
    var progress: Double
    var color: Color

    func makeNSView(context: Context) -> PausedRingView { PausedRingView() }

    func updateNSView(_ view: PausedRingView, context: Context) {
        view.show(progress: progress, color: color.resolve(in: context.environment).cgColor)
    }
}

final class PausedRingView: NSView {
    private static let fadeKey = "pausedFade"
    /// A sublayer, so the fade never competes with the opacity AppKit and SwiftUI set on the view's own layer.
    private let ring = CAShapeLayer()
    private var progress = 0.0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        ring.fillColor = nil
        ring.lineWidth = 1.5
        ring.lineCap = .round
        layer?.addSublayer(ring)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Same top-left origin as SwiftUI, so the shape's path needs no flipping.
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(progress: Double, color: CGColor) {
        withoutImplicitAnimation { ring.strokeColor = color }
        guard progress != self.progress else { return }
        self.progress = progress
        updatePath()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updatePath()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScale()
        watchForDroppedFade()
        keepFading()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    private func updatePath() {
        withoutImplicitAnimation {
            ring.frame = bounds
            ring.path = Capsule().inset(by: 1).trim(from: 0, to: progress).path(in: bounds).cgPath
        }
    }

    private func updateScale() {
        guard let scale = window?.backingScaleFactor else { return }
        withoutImplicitAnimation { ring.contentsScale = scale }
    }

    /// The window server can drop animations while the app or its window is hidden or the display sleeps.
    /// Watches only while in a window, so SwiftUI's off-screen sizing copies register nothing.
    private func watchForDroppedFade() {
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        center.removeObserver(self, name: NSApplication.didUnhideNotification, object: nil)
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        workspace.removeObserver(self, name: NSWorkspace.screensDidWakeNotification, object: nil)
        guard let window else { return }
        center.addObserver(self, selector: #selector(keepFading), name: NSApplication.didUnhideNotification, object: nil)
        center.addObserver(self, selector: #selector(keepFading), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        workspace.addObserver(self, selector: #selector(keepFading), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    /// Starts the fade, or restarts it if Core Animation dropped it. Leaves a fade that is still going alone.
    @objc private func keepFading() {
        guard window != nil, ring.animation(forKey: Self.fadeKey) == nil else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0.35
        fade.duration = 2
        fade.autoreverses = true
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fade.isRemovedOnCompletion = false
        ring.add(fade, forKey: Self.fadeKey)
    }

    private func withoutImplicitAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
#endif
