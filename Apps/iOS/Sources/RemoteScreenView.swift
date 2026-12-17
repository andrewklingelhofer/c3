import AVFoundation
import SwiftUI
import OtoniCore
import UIKit

/// Shows the Mac's screen (live H.264 video or the latest glance frame).
///
/// When `interactive` (full screen):
/// - tap: click where you tap (tap twice quickly = double click)
/// - two-finger tap: right click
/// - long-press then drag: click and drag
/// - two-finger drag: scroll
/// - pinch: zoom the view; one finger pans while zoomed
struct RemoteScreenView: UIViewRepresentable {
    var image: UIImage?
    var sink: VideoSink? = nil
    var sinkSize: CGSize? = nil
    var interactive: Bool
    var pointer: RemotePointer? = nil
    /// Magnification of the picture when it isn't `interactive` (set by pinching the trackpad).
    /// The zoomed view follows the pointer.
    var zoom: CGFloat = 1
    var send: (InputEvent) -> Void = { _ in }

    func makeUIView(context: Context) -> RemoteScreenUIView { RemoteScreenUIView() }

    func updateUIView(_ v: RemoteScreenUIView, context: Context) {
        v.send = send
        v.pointer = pointer
        v.interactive = interactive
        v.viewZoom = zoom
        v.setImage(image)
        v.setSink(sink, size: sinkSize)
    }

    static func dismantleUIView(_ v: RemoteScreenUIView, coordinator: ()) {
        v.setSink(nil, size: nil)
    }
}

final class RemoteScreenUIView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    var send: (InputEvent) -> Void = { _ in }
    var interactive = false {
        didSet {
            guard interactive != oldValue else { return }
            gestures.forEach { $0.isEnabled = interactive }
            scroll.pinchGestureRecognizer?.isEnabled = interactive
            scroll.panGestureRecognizer.isEnabled = interactive
            if !interactive {
                scroll.zoomScale = 1
                applyViewZoom()
            } else {
                pointerRing.transform = .identity
            }
        }
    }

    private let scroll = UIScrollView()
    private let content = UIView()
    private let pointerRing = UIView(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
    var pointer: RemotePointer? {
        didSet { updatePointer() }
    }

    // Use the fitted video bounds, including any letterboxing on the phone.
    private func updatePointer() {
        pointerRing.isHidden = pointer == nil
        guard let pointer else { return }
        focus = CGPoint(x: CGFloat(pointer.x), y: CGFloat(pointer.y))
        pointerRing.center = CGPoint(x: CGFloat(pointer.x) * content.bounds.width,
                                     y: CGFloat(pointer.y) * content.bounds.height)
        pointerRing.backgroundColor = UIColor.black.withAlphaComponent(pointer.dragging ? 0.65 : 0.25)
        followFocus()
    }

    // MARK: Zoom from the trackpad

    /// Where the Mac pointer last was, normalized. The zoomed view keeps this spot on screen.
    private var focus = CGPoint(x: 0.5, y: 0.5)
    var viewZoom: CGFloat = 1 {
        didSet {
            guard viewZoom != oldValue, !interactive else { return }
            applyViewZoom()
        }
    }

    /// Zooms around the pointer: the spot under it stays where it is on the phone.
    private func applyViewZoom() {
        let target = min(scroll.maximumZoomScale, max(scroll.minimumZoomScale, viewZoom))
        let before = CGPoint(x: focus.x * content.frame.width - scroll.contentOffset.x,
                             y: focus.y * content.frame.height - scroll.contentOffset.y)
        scroll.zoomScale = target
        centerContent()
        if target > scroll.minimumZoomScale + 0.001 {
            scroll.contentOffset = clamped(CGPoint(x: focus.x * content.frame.width - before.x,
                                                   y: focus.y * content.frame.height - before.y))
        }
        // Keep the pointer ring the same size on the phone.
        pointerRing.transform = CGAffineTransform(scaleX: 1 / target, y: 1 / target)
        followFocus()
    }

    /// Pans the zoomed view just enough to keep the pointer away from its edges.
    private func followFocus() {
        guard !interactive, scroll.zoomScale > scroll.minimumZoomScale + 0.001, bounds.width > 0 else { return }
        let p = CGPoint(x: focus.x * content.frame.width, y: focus.y * content.frame.height)
        let margin = CGSize(width: bounds.width * 0.2, height: bounds.height * 0.2)
        var offset = scroll.contentOffset
        offset.x = min(max(offset.x, p.x - bounds.width + margin.width), p.x - margin.width)
        offset.y = min(max(offset.y, p.y - bounds.height + margin.height), p.y - margin.height)
        offset = clamped(offset)
        if offset != scroll.contentOffset { scroll.contentOffset = offset }
    }

    private func clamped(_ offset: CGPoint) -> CGPoint {
        let inset = scroll.contentInset
        let maxX = max(-inset.left, content.frame.width - bounds.width)
        let maxY = max(-inset.top, content.frame.height - bounds.height)
        return CGPoint(x: min(max(offset.x, -inset.left), maxX), y: min(max(offset.y, -inset.top), maxY))
    }

    private let imageView = UIImageView()
    private let sampleLayer = AVSampleBufferDisplayLayer()
    private weak var sink: VideoSink?
    private var contentSize = CGSize(width: 16, height: 10)
    private var lastScroll = CGPoint.zero
    private var gestures: [UIGestureRecognizer] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        scroll.delegate = self
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.panGestureRecognizer.maximumNumberOfTouches = 1
        scroll.panGestureRecognizer.isEnabled = false
        scroll.pinchGestureRecognizer?.isEnabled = false
        addSubview(scroll)
        scroll.addSubview(content)

        imageView.contentMode = .scaleAspectFit
        content.addSubview(imageView)
        sampleLayer.videoGravity = .resizeAspect
        content.layer.addSublayer(sampleLayer)
        pointerRing.isUserInteractionEnabled = false
        pointerRing.isHidden = true
        pointerRing.layer.cornerRadius = 9
        pointerRing.layer.borderWidth = 2
        pointerRing.layer.borderColor = UIColor.white.cgColor
        content.addSubview(pointerRing)

        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        let twoTap = UITapGestureRecognizer(target: self, action: #selector(onTwoFingerTap(_:)))
        twoTap.numberOfTouchesRequired = 2
        let press = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        press.minimumPressDuration = 0.35
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onTwoFingerPan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.delegate = self
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(onHover(_:)))
        let secondary = UITapGestureRecognizer(target: self, action: #selector(onTwoFingerTap(_:)))
        secondary.buttonMaskRequired = .secondary
        secondary.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(onTwoFingerPan(_:)))
        wheel.allowedScrollTypesMask = .all
        wheel.allowedTouchTypes = []
        gestures = [tap, twoTap, press, pan, hover, secondary, wheel]
        for g in gestures {
            g.isEnabled = false
            content.addGestureRecognizer(g)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    @MainActor
    func setSink(_ newSink: VideoSink?, size: CGSize?) {
        if newSink !== sink {
            sink?.detach(sampleLayer)
            sink = newSink
            newSink?.attach(sampleLayer)
        }
        sampleLayer.isHidden = newSink == nil
        if let size, size.width > 0, newSink != nil, size != contentSize {
            contentSize = size
            setNeedsLayout()
        }
    }

    func setImage(_ img: UIImage?) {
        guard img !== imageView.image else { return }
        imageView.image = img
        imageView.isHidden = img == nil
        if let img, img.size != contentSize {
            contentSize = img.size
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds
        guard bounds.width > 0, contentSize.width > 0 else { return }
        let s = min(bounds.width / contentSize.width, bounds.height / contentSize.height)
        let fit = CGSize(width: contentSize.width * s, height: contentSize.height * s)
        let zoom = scroll.zoomScale
        scroll.zoomScale = 1
        content.frame = CGRect(origin: .zero, size: fit)
        updatePointer()
        imageView.frame = content.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sampleLayer.frame = content.bounds
        CATransaction.commit()
        scroll.contentSize = fit
        scroll.zoomScale = zoom
        centerContent()
        followFocus()
    }

    private func centerContent() {
        let w = content.frame.width, h = content.frame.height
        let inset = UIEdgeInsets(top: max(0, (bounds.height - h) / 2), left: max(0, (bounds.width - w) / 2), bottom: 0, right: 0)
        scroll.contentInset = inset
        // Setting an inset doesn't move the scroll position; without this the top of the screen is cut off.
        if scroll.zoomScale <= scroll.minimumZoomScale + 0.001 {
            scroll.contentOffset = CGPoint(x: -inset.left, y: -inset.top)
        }
    }

    // MARK: Delegates

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent() }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other is UIPinchGestureRecognizer
    }

    // MARK: Gestures

    /// Normalized position inside the remote display, from the content view's own (unzoomed) bounds.
    private func normalized(_ g: UIGestureRecognizer) -> (Double, Double) {
        let p = g.location(in: content)
        let b = content.bounds
        return (Double(p.x / max(b.width, 1)), Double(p.y / max(b.height, 1)))
    }

    @objc private func onHover(_ g: UIHoverGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        let (x, y) = normalized(g)
        send(.pointerMove(x: x, y: y))
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let (x, y) = normalized(g)
        send(.pointerMove(x: x, y: y))
        send(.pointerButton(button: .left, down: true, x: x, y: y))
        send(.pointerButton(button: .left, down: false, x: x, y: y))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @objc private func onTwoFingerTap(_ g: UITapGestureRecognizer) {
        let (x, y) = normalized(g)
        send(.pointerMove(x: x, y: y))
        send(.pointerButton(button: .right, down: true, x: x, y: y))
        send(.pointerButton(button: .right, down: false, x: x, y: y))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    @objc private func onLongPress(_ g: UILongPressGestureRecognizer) {
        let (x, y) = normalized(g)
        switch g.state {
        case .began:
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            send(.pointerMove(x: x, y: y))
            send(.pointerButton(button: .left, down: true, x: x, y: y))
        case .changed:
            send(.pointerMove(x: x, y: y))
        case .ended, .cancelled, .failed:
            send(.pointerButton(button: .left, down: false, x: x, y: y))
        default:
            break
        }
    }

    @objc private func onTwoFingerPan(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        switch g.state {
        case .began:
            lastScroll = .zero
            let (x, y) = normalized(g)
            send(.pointerMove(x: x, y: y)) // scroll whatever is under the fingers
        case .changed:
            let d = CGPoint(x: t.x - lastScroll.x, y: t.y - lastScroll.y)
            lastScroll = t
            send(.scroll(dx: Double(d.x) * 2, dy: Double(d.y) * 2))
        default:
            break
        }
    }
}

// MARK: - Indirect trackpad

/// Separate from the screen's pinch/zoom recognizers. Report incremental deltas
/// so lifting a finger and starting a new stroke never resets the pointer.
struct TrackpadSurface: UIViewRepresentable {
    var move: (CGPoint, CGFloat) -> Void
    var scroll: (CGPoint, Bool) -> Void
    var click: (MouseButton) -> Void
    var drag: (Bool) -> Void
    /// The refresh rate of the screen this pad is on now (the Duo's two screens can differ).
    var refreshRate: (Int) -> Void = { _ in }
    /// Pinch: the change in scale since the last call (1.1 = 10% larger).
    var zoom: (CGFloat) -> Void = { _ in }

    func makeUIView(context: Context) -> Pad {
        let view = Pad(frame: .zero)
        view.input = self
        return view
    }

    func updateUIView(_ view: Pad, context: Context) { view.input = self }

    final class Pad: UIView, UIGestureRecognizerDelegate {
        var input: TrackpadSurface?
        private var previous = CGPoint.zero
        private var scrolling = false
        /// What the current two-finger gesture turned out to be, so a pinch doesn't also scroll the Mac.
        private enum TwoFinger { case undecided, scroll, pinch }
        private var twoFinger = TwoFinger.undecided
        private var scrolled: CGFloat = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            isMultipleTouchEnabled = true
            let tap = UITapGestureRecognizer(target: self, action: #selector(click(_:)))
            let right = UITapGestureRecognizer(target: self, action: #selector(click(_:)))
            right.numberOfTouchesRequired = 2
            tap.require(toFail: right)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
            pan.maximumNumberOfTouches = 2
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(onHold(_:)))
            hold.minimumPressDuration = 0.35
            addGestureRecognizer(tap)
            addGestureRecognizer(right)
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
            pinch.delegate = self
            pan.delegate = self
            addGestureRecognizer(pan)
            addGestureRecognizer(hold)
            addGestureRecognizer(pinch)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            (g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer) || (g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
        }

        @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .began:
                twoFinger = .undecided
                scrolled = 0
            case .changed:
                // Fingers that moved apart or together by 8% before travelling far are pinching.
                if twoFinger == .undecided, abs(g.scale - 1) > 0.08 {
                    twoFinger = .pinch
                    g.scale = 1
                }
                guard twoFinger == .pinch else { return }
                input?.zoom(g.scale)
                g.scale = 1
            default:
                twoFinger = .undecided
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let screen = window?.windowScene?.screen { input?.refreshRate(screen.maximumFramesPerSecond) }
        }

        @objc private func click(_ g: UITapGestureRecognizer) {
            input?.click(g.numberOfTouchesRequired == 2 ? .right : .left)
        }

        @objc private func onPan(_ g: UIPanGestureRecognizer) {
            guard g.state == .began || g.state == .changed else { return }
            let delta = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            if g.state == .began { scrolling = false }
            if g.numberOfTouches == 2 {
                if twoFinger == .undecided {
                    scrolled += abs(delta.x) + abs(delta.y)
                    if scrolled > 24 { twoFinger = .scroll }
                }
                guard twoFinger != .pinch else { return }
                input?.scroll(delta, !scrolling)
                scrolling = true
            } else if !scrolling {
                input?.move(delta, bounds.width)
            }
        }

        @objc private func onHold(_ g: UILongPressGestureRecognizer) {
            let p = g.location(in: self)
            switch g.state {
            case .began:
                previous = p
                input?.drag(true)
            case .changed:
                input?.move(CGPoint(x: p.x - previous.x, y: p.y - previous.y), bounds.width)
                previous = p
            case .ended, .failed, .cancelled:
                input?.drag(false)
            default: break
            }
        }
    }
}
