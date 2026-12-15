import AVFoundation
import SwiftUI
import TetherCore
import UIKit
@preconcurrency import WebRTC

/// Shows the Mac's screen (live WebRTC video or the latest glance frame).
///
/// When `interactive` (full screen):
/// - tap: click where you tap (tap twice quickly = double click)
/// - two-finger tap: right click
/// - long-press then drag: click and drag
/// - two-finger drag: scroll
/// - pinch: zoom the view; one finger pans while zoomed
struct RemoteScreenView: UIViewRepresentable {
    var track: RTCVideoTrack?
    var image: UIImage?
    var sink: VideoSink? = nil
    var sinkSize: CGSize? = nil
    var interactive: Bool
    var send: (InputEvent) -> Void = { _ in }

    func makeUIView(context: Context) -> RemoteScreenUIView { RemoteScreenUIView() }

    func updateUIView(_ v: RemoteScreenUIView, context: Context) {
        v.send = send
        v.interactive = interactive
        v.setTrack(track)
        v.setImage(track == nil ? image : nil)
        v.setSink(sink, size: sinkSize)
    }

    static func dismantleUIView(_ v: RemoteScreenUIView, coordinator: ()) {
        v.setTrack(nil)
        v.setSink(nil, size: nil)
    }
}

final class RemoteScreenUIView: UIView, UIScrollViewDelegate, RTCVideoViewDelegate, UIGestureRecognizerDelegate {
    var send: (InputEvent) -> Void = { _ in }
    var interactive = false {
        didSet {
            guard interactive != oldValue else { return }
            gestures.forEach { $0.isEnabled = interactive }
            scroll.pinchGestureRecognizer?.isEnabled = interactive
            scroll.panGestureRecognizer.isEnabled = interactive
            if !interactive { scroll.zoomScale = 1 }
        }
    }

    private let scroll = UIScrollView()
    private let content = UIView()
    private let video = RTCMTLVideoView()
    private let imageView = UIImageView()
    private let sampleLayer = AVSampleBufferDisplayLayer()
    private weak var sink: VideoSink?
    private var track: RTCVideoTrack?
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

        video.videoContentMode = .scaleAspectFit
        video.delegate = self
        video.isUserInteractionEnabled = false
        imageView.contentMode = .scaleAspectFit
        content.addSubview(imageView)
        content.addSubview(video)
        sampleLayer.videoGravity = .resizeAspect
        content.layer.addSublayer(sampleLayer)

        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        let twoTap = UITapGestureRecognizer(target: self, action: #selector(onTwoFingerTap(_:)))
        twoTap.numberOfTouchesRequired = 2
        let press = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        press.minimumPressDuration = 0.35
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onTwoFingerPan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.delegate = self
        gestures = [tap, twoTap, press, pan]
        for g in gestures {
            g.isEnabled = false
            content.addGestureRecognizer(g)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func setTrack(_ t: RTCVideoTrack?) {
        guard t !== track else { return }
        track?.remove(video)
        track = t
        t?.add(video)
        video.isHidden = t == nil
    }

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
        video.frame = content.bounds
        imageView.frame = content.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sampleLayer.frame = content.bounds
        CATransaction.commit()
        scroll.contentSize = fit
        scroll.zoomScale = zoom
        centerContent()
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

    func videoView(_ videoView: any RTCVideoRenderer, didChangeVideoSize size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        contentSize = size
        setNeedsLayout()
    }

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
