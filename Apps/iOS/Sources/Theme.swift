import SwiftUI

/// C3 graphite and mint palette. The app is dark: the names are roles (page, text, accent), kept from
/// the original light theme.
enum Palette {
    /// Page background.
    static let cream = Color(hex: 0x0D1317)
    /// Faint mint at the bottom of the page.
    static let mintWash = Color(hex: 0x0F201F)
    static let surface = Color.white.opacity(0.08)
    static let surface2 = Color(hex: 0x1B252B)
    /// Primary text.
    static let ink = Color(hex: 0xEAF2F4)
    static let secondary = Color(hex: 0x95A7B0)
    static let sage = Color(hex: 0x5FB3AA)
    /// Accent: tint, links and filled buttons with white text.
    static let sageDeep = Color(hex: 0x35A99B)
    /// Trackpad while dragging.
    static let mint = Color(hex: 0x1F5A52)
    static let blue = Color(hex: 0x8CACC9)
    static let blueDeep = Color(hex: 0x496E91)
    static let shadow = Color.black
    static let terracotta = Color(hex: 0xC98B78)
    /// Tint of glass controls.
    static let glass = Color(hex: 0x1A242A)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension Animation {
    /// The one animation the app uses: a quiet crossfade.
    static let calm = Animation.easeInOut(duration: 0.3)
}

extension Font {
    static func rounded(_ style: Font.TextStyle, _ weight: Font.Weight = .semibold) -> Font {
        .system(style, design: .rounded, weight: weight)
    }
}

extension View {
    /// Dark, graphite-tinted Liquid Glass with a soft shadow.
    /// `strength` is the tint opacity; raise it over dark content (full screen) so the glass stays cream.
    func creamGlass<S: Shape>(in shape: S, tint: Color = Palette.glass, strength: Double = 0.55, interactive: Bool = false) -> some View {
        self
            .glassEffect(interactive ? .regular.tint(tint.opacity(strength)).interactive() : .regular.tint(tint.opacity(strength)), in: shape)
            .shadow(color: Palette.shadow.opacity(strength > 0.7 ? 0 : 0.22), radius: 14, y: 6)
    }
}

/// Graphite → faint mint behind everything.
struct Backdrop: View {
    var body: some View {
        LinearGradient(colors: [Palette.cream, Palette.cream, Palette.mintWash], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

/// Full-width primary button (sage).
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.rounded(.headline))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(Capsule().fill(Palette.sageDeep))
            .glassEffect(.regular.tint(Palette.sageDeep.opacity(0.6)).interactive(), in: .capsule)
            .shadow(color: Palette.sageDeep.opacity(0.3), radius: 14, y: 8)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.calm, value: configuration.isPressed)
    }
}

/// Full-width secondary button (cream glass, ink text).
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.rounded(.headline))
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .creamGlass(in: Capsule(), interactive: true)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.calm, value: configuration.isPressed)
    }
}
