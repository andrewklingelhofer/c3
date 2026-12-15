import AppKit
import ApplicationServices
import SwiftUI

/// The "Drag Otoni into the list above" helper that appears over System Settings' Accessibility pane.
///
/// - Sits over the bottom edge of the System Settings window (follows it if it moves).
/// - The row is a real AppKit drag source that puts Otoni.app's *file URL* on the pasteboard, exactly like
///   dragging the app from Finder, which is what System Settings' privacy list accepts.
/// - Non-activating, so System Settings stays focused while you drag.
/// - Closes itself with a ✓ as soon as macOS reports the permission is granted.
@MainActor
final class DragHelperPanel {
    static let shared = DragHelperPanel()

    private var panel: NSPanel?
    private var timer: Timer?
    private let model = DragHelperModel()
    private var size = NSSize(width: 460, height: 116)

    var isVisible: Bool { panel?.isVisible == true }

    func show() {
        model.granted = AXIsProcessTrusted()
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.becomesKeyOnlyIfNeeded = true
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isMovableByWindowBackground = false // dragging must start a file drag, not move the panel
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.appearance = NSAppearance(named: .darkAqua)
            let host = NSHostingView(rootView: DragHelperView(model: model, onClose: { [weak self] in self?.dismiss() }))
            host.frame = NSRect(origin: .zero, size: size)
            host.autoresizingMask = [.width, .height]
            p.contentView = host
            panel = p
        }
        guard let panel else { return }
        // Make sure the privacy list is visible to drop onto.
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.activate()
        panel.setFrame(targetFrame() ?? NSRect(origin: fallbackOrigin(), size: size), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 1 }
        startTimer()
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 },
                                             completionHandler: { [weak panel] in MainActor.assumeIsolated { panel?.orderOut(nil) } })
    }

    /// Follow System Settings and watch for the permission being granted.
    private func startTimer() {
        timer?.invalidate()
        var ticks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, panel.isVisible else { t.invalidate(); return }
                ticks += 1
                if AXIsProcessTrusted() {
                    if !self.model.granted {
                        self.model.granted = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.dismiss() }
                    }
                    return
                }
                // Snap (no sliding) to the list in System Settings when it moves or resizes.
                if let target = self.targetFrame(), !panel.frame.equalTo(target) {
                    panel.setFrame(target, display: true)
                }
                if ticks > 4 * 300 { self.dismiss() } // give up after 5 minutes
            }
        }
    }

    /// Lines the panel up with the app list in System Settings' privacy pane: same left edge and width as
    /// the list, sitting just above its +/– bar. (Measured on macOS 26/27: the sidebar plus padding is
    /// ~251 pt, the list has a ~22 pt right inset, and the +/– bar is ~30 pt tall.)
    private func targetFrame() -> NSRect? {
        guard let f = Self.systemSettingsFrame() else { return nil }
        let listX = f.minX + 251
        let listWidth = max(360, f.width - 251 - 22)
        size.width = listWidth
        return NSRect(x: listX, y: f.minY + 34, width: listWidth, height: size.height)
    }

    private func fallbackOrigin() -> NSPoint {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: screen.midX - size.width / 2, y: screen.minY + 72)
    }

    /// System Settings' main window, in Cocoa (bottom-left origin) coordinates.
    private static func systemSettingsFrame() -> NSRect? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in info {
            guard let owner = w[kCGWindowOwnerName as String] as? String,
                  owner == "System Settings" || owner == "System Preferences",
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let width = b["Width"], let height = b["Height"],
                  width > 300, height > 300
            else { continue }
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            return NSRect(x: x, y: primaryHeight - (y + height), width: width, height: height)
        }
        return nil
    }
}

@MainActor
final class DragHelperModel: ObservableObject {
    @Published var granted = false
}

struct DragHelperView: View {
    @ObservedObject var model: DragHelperModel
    var onClose: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: model.granted ? "checkmark.circle.fill" : "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(model.granted ? Color.green : Color.accentColor)
                if model.granted {
                    Text("Otoni can now control this Mac").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                } else {
                    (Text("Drag ") + Text("Otoni").bold().foregroundStyle(.white) + Text(" into the list above"))
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Close")
            }

            ZStack {
                HStack(spacing: 12) {
                    AppIconView(size: 30)
                    Text("Otoni").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "line.3.horizontal").foregroundStyle(.white.opacity(0.35))
                }
                .padding(.horizontal, 14)
                .frame(height: 50)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.12 : 0.07)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
                // The actual drag source sits on top of the row.
                AppDragSource().frame(height: 50)
            }
            .opacity(model.granted ? 0.4 : 1)
            .onHover { hovering = $0 }
            .animation(.easeInOut(duration: 0.15), value: hovering)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.13).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.easeInOut(duration: 0.25), value: model.granted)
        .preferredColorScheme(.dark)
    }
}

/// Transparent AppKit view that starts a real file drag of Otoni.app (same pasteboard contents as Finder).
struct AppDragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> DragSourceView { DragSourceView() }
    func updateNSView(_ nsView: DragSourceView, context: Context) {}
}

final class DragSourceView: NSView, NSDraggingSource {
    private var downEvent: NSEvent?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } // works without activating Otoni

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        downEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) > 3 else { return }
        downEvent = nil

        let url = Bundle.main.bundleURL as NSURL
        let item = NSDraggingItem(pasteboardWriter: url)
        let icon = Self.dragIcon()
        let p = convert(down.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48), contents: icon)
        beginDraggingSession(with: [item], event: down, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    /// Otoni's icon for the drag preview (3D app icon render when bundled, otherwise the system icon).
    @MainActor static func dragIcon() -> NSImage {
        let img = Art.cgImage(Art.appIcon).map { NSImage(cgImage: $0, size: NSSize(width: 48, height: 48)) }
            ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        img.size = NSSize(width: 48, height: 48)
        return img
    }
}
