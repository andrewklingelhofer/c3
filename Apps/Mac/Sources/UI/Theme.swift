import AppKit
import SwiftUI

// MARK: - Tokens

/// 4-pt spacing scale.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// Warm, calm palette: matte pebbles on cream.
enum Theme {
    static let cream = Color(hex: 0xF9F3EE)
    static let creamNS = NSColor(srgbRed: 0xF9 / 255, green: 0xF3 / 255, blue: 0xEE / 255, alpha: 1)
    static let surface = Color.white.opacity(0.72)
    static let surfaceSunk = Color(hex: 0xF2ECE5)
    static let ink = Color(hex: 0x2F3A2F)
    static let secondaryText = Color(hex: 0x6E7468)
    static let tertiaryText = Color(hex: 0x6E7468, opacity: 0.62)
    static let sage = Color(hex: 0x8C9D79)
    static let sageDeep = Color(hex: 0x6F8060)
    static let mint = Color(hex: 0xC6D8BC)
    static let blue = Color(hex: 0x92A5B9)
    static let blueDeep = Color(hex: 0x6F86A0)
    static let clay = Color(hex: 0xC99A78)
    static let shadow = Color(hex: 0xA39A8F)
    static let hairline = Color(hex: 0x2F3A2F, opacity: 0.08)

    /// Primary actions and "on" states.
    static let accent = sage

    /// The only motion in the UI: a short crossfade.
    static let fade = Animation.easeInOut(duration: 0.3)
}

enum Fonts {
    static let title = Font.system(size: 28, weight: .semibold, design: .rounded)
    static let subtitle = Font.system(size: 15, design: .rounded)
    static let headline = Font.system(size: 14, weight: .semibold, design: .rounded)
    static let body = Font.system(size: 13, weight: .regular)
    static let label = Font.system(size: 13, weight: .medium)
    static let caption = Font.system(size: 11.5, weight: .regular)
    static let section = Font.system(size: 11, weight: .semibold, design: .rounded)
}

extension View {
    /// A soft raised surface: translucent white on cream, with a low warm shadow.
    func surface(cornerRadius: CGFloat = 18, shadow: Bool = true) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Theme.surface)
                .shadow(color: Theme.shadow.opacity(shadow ? 0.16 : 0), radius: 14, y: 6)
        }
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Color.white.opacity(0.9), lineWidth: 0.5))
    }

    /// Light, cream-tinted Liquid Glass for small floating controls.
    func creamGlass<S: Shape>(in shape: S) -> some View {
        glassEffect(.regular.tint(Theme.cream.opacity(0.55)), in: shape)
    }
}

// MARK: - Buttons

/// Sage capsule with cream text.
struct PrimaryButtonStyle: ButtonStyle {
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 14, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 16 : 22)
            .frame(height: compact ? 30 : 38)
            .background {
                // Deep sage keeps white text readable (light sage was too low-contrast).
                Capsule()
                    .fill(Theme.sageDeep.opacity(configuration.isPressed ? 0.85 : 1))
                    .shadow(color: Theme.sageDeep.opacity(isEnabled ? 0.28 : 0), radius: 8, y: 3)
            }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Soft white capsule with ink text.
struct SecondaryButtonStyle: ButtonStyle {
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 14, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, compact ? 14 : 20)
            .frame(height: compact ? 30 : 38)
            .background {
                Capsule()
                    .fill(configuration.isPressed ? Theme.surfaceSunk : Color.white.opacity(0.85))
                    .shadow(color: Theme.shadow.opacity(0.2), radius: 6, y: 2)
            }
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Round soft-white icon button (back chevron, gear).
struct CircleButtonStyle: ButtonStyle {
    var size: CGFloat = 38

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.34, weight: .semibold))
            .foregroundStyle(Theme.ink.opacity(0.8))
            .frame(width: size, height: size)
            .background {
                Circle()
                    .fill(configuration.isPressed ? Theme.surfaceSunk : Color.white.opacity(0.85))
                    .shadow(color: Theme.shadow.opacity(0.2), radius: 6, y: 2)
            }
            .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.5))
            .contentShape(Circle())
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Small cream glass capsule with an icon and a word. Lit when `on`.
struct GlassChip: View {
    var icon: String
    var text: String
    var on = true

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(on ? Theme.sageDeep : Theme.tertiaryText)
            Text(text)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(on ? Theme.ink : Theme.tertiaryText)
        }
        .padding(.horizontal, 11)
        .frame(height: 28)
        .creamGlass(in: Capsule())
    }
}

/// Dot + word status, used inline.
struct StatusDot: View {
    var color: Color
    var text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(Fonts.caption).foregroundStyle(Theme.secondaryText)
        }
    }
}

// MARK: - Keycaps

/// Turns "ctrl+shift+space" into displayable key labels.
enum ShortcutDisplay {
    static let fallback = "ctrl+space"

    static func keys(_ shortcut: String) -> [String] {
        let parts = shortcut.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.map { p in
            switch p {
            case "cmd", "command", "⌘": "⌘"
            case "shift", "⇧": "⇧"
            case "opt", "option", "alt", "⌥": "⌥"
            case "ctrl", "control", "⌃": "⌃"
            case "fn": "fn"
            case "space": "Space"
            case "return": "↩"
            case "tab": "⇥"
            case "delete": "⌫"
            case "forwarddelete": "⌦"
            case "escape", "esc": "esc"
            case "up": "↑"
            case "down": "↓"
            case "left": "←"
            case "right": "→"
            default: p.count <= 3 ? p.uppercased() : p.capitalized
            }
        }
    }
}

struct KeyCap: View {
    var label: String
    var size: CGFloat = 11

    var body: some View {
        Text(label)
            .font(.system(size: size, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, label.count > 1 ? size * 0.5 : 0)
            .frame(minWidth: size * 1.8, minHeight: size * 1.8)
            .background(RoundedRectangle(cornerRadius: size * 0.42, style: .continuous).fill(Theme.surfaceSunk))
            .overlay(RoundedRectangle(cornerRadius: size * 0.42, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.5))
    }
}

struct KeyCaps: View {
    var shortcut: String
    var size: CGFloat = 11

    var body: some View {
        HStack(spacing: size * 0.25) {
            ForEach(Array(ShortcutDisplay.keys(shortcut).enumerated()), id: \.offset) { _, k in
                KeyCap(label: k, size: size)
            }
        }
    }
}

/// Click, then press a key combination. Writes strings InputInjector.parseShortcut understands.
struct ShortcutRecorder: View {
    @Binding var shortcut: String
    var size: CGFloat = 11
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            HStack(spacing: 6) {
                if recording {
                    Circle().fill(Theme.clay).frame(width: 6, height: 6)
                    Text("Press keys…").font(.system(size: size + 1, weight: .medium)).foregroundStyle(Theme.ink)
                } else if shortcut.isEmpty {
                    Text("Record").font(.system(size: size + 1, weight: .medium)).foregroundStyle(Theme.accent)
                } else {
                    KeyCaps(shortcut: shortcut, size: size)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: size * 2.5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(recording ? Theme.surfaceSunk : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(recording ? Theme.accent : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(recording ? "Esc to cancel · ⌫ to clear" : "Click to change")
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods.isEmpty && event.keyCode == 53 { stop(); return nil }               // esc cancels
            if mods.isEmpty && event.keyCode == 51 { shortcut = ""; stop(); return nil } // ⌫ clears
            if let s = Self.string(for: event) {
                shortcut = s
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    static func string(for event: NSEvent) -> String? {
        let named: [UInt16: String] = [
            49: "space", 36: "return", 48: "tab", 51: "delete", 117: "forwardDelete", 53: "escape",
            126: "up", 125: "down", 123: "left", 124: "right", 115: "home", 119: "end",
            122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6",
            98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
        ]
        let flags = event.modifierFlags
        var parts: [String] = []
        if flags.contains(.control) { parts.append("ctrl") }
        if flags.contains(.option) { parts.append("option") }
        if flags.contains(.shift) { parts.append("shift") }
        if flags.contains(.command) { parts.append("cmd") }
        let key: String
        if let n = named[event.keyCode] {
            key = n
        } else if let c = event.charactersIgnoringModifiers?.lowercased().first, !c.isWhitespace {
            key = String(c)
        } else {
            return nil
        }
        // A bare letter would fire while typing; require a modifier unless it's a function key.
        if parts.isEmpty && !key.hasPrefix("f") { return nil }
        if parts.isEmpty && key.count == 1 { return nil }
        return (parts + [key]).joined(separator: "+")
    }
}

// MARK: - App icon

/// The app's own icon (from the AppIcon asset).
struct AppIconView: View {
    var size: CGFloat = 40

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage ?? NSImage())
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

// MARK: - Window plumbing

/// Reaches the hosting NSWindow so we can tweak chrome SwiftUI doesn't expose.
struct WindowConfigurator: NSViewRepresentable {
    var configure: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { Probe(configure: configure) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Probe: NSView {
        let configure: (NSWindow) -> Void
        init(configure: @escaping (NSWindow) -> Void) {
            self.configure = configure
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [configure] in configure(window) }
        }
    }
}

extension View {
    func configureWindow(_ configure: @escaping (NSWindow) -> Void) -> some View {
        background(WindowConfigurator(configure: configure).frame(width: 0, height: 0))
    }

    /// Hidden-titlebar cream window: only the close (and optionally minimize) button, draggable by its background.
    func otoniWindow(minimize: Bool = false) -> some View {
        configureWindow { w in
            w.standardWindowButton(.zoomButton)?.isHidden = true
            w.standardWindowButton(.miniaturizeButton)?.isHidden = !minimize
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.appearance = NSAppearance(named: .aqua)
            w.backgroundColor = Theme.creamNS
        }
        .preferredColorScheme(.light)
    }

    /// Reports the window's titlebar height (the top safe-area inset) into `inset`.
    func readTitlebarInset(_ inset: Binding<CGFloat>) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: TitlebarInsetKey.self, value: g.safeAreaInsets.top)
        })
        .onPreferenceChange(TitlebarInsetKey.self) { inset.wrappedValue = $0 }
    }
}

struct TitlebarInsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Lays `content` out at exactly `size`, edge to edge under a transparent titlebar,
/// while keeping the window itself exactly `size` (SwiftUI would otherwise add the titlebar height).
struct FullBleedWindowContent<Content: View>: View {
    var size: CGSize
    @ViewBuilder var content: Content
    @State private var inset: CGFloat = 0

    var body: some View {
        Color.clear
            .frame(width: size.width, height: max(0, size.height - inset))
            .overlay(alignment: .bottom) {
                content.frame(width: size.width, height: size.height)
            }
            .configureWindow { w in
                // Frame minus the content layout rect is the titlebar band.
                let band = w.frame.height - w.contentLayoutRect.height
                if band > 0, inset == 0 { inset = band }
            }
    }
}
