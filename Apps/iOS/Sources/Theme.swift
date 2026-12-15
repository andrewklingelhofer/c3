import SwiftUI

/// Warm, calm palette: cream paper, matte sage and dusty-blue pebbles.
enum Palette {
    static let cream = Color(hex: 0xF9F3EE)
    static let mintWash = Color(hex: 0xEEF3EA)
    static let surface = Color.white.opacity(0.7)
    static let surface2 = Color(hex: 0xF2ECE5)
    static let ink = Color(hex: 0x2F3A2F)
    static let secondary = Color(hex: 0x6E7468)
    static let sage = Color(hex: 0x8C9D79)
    static let sageDeep = Color(hex: 0x6F8060)
    static let mint = Color(hex: 0xC6D8BC)
    static let blue = Color(hex: 0x92A5B9)
    static let blueDeep = Color(hex: 0x6F86A0)
    static let shadow = Color(hex: 0xA39A8F)
    static let terracotta = Color(hex: 0xC98B78)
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
    /// Light, cream-tinted Liquid Glass with a soft warm shadow.
    /// `strength` is the tint opacity; raise it over dark content (full screen) so the glass stays cream.
    func creamGlass<S: Shape>(in shape: S, tint: Color = .white, strength: Double = 0.55, interactive: Bool = false) -> some View {
        self
            .glassEffect(interactive ? .regular.tint(tint.opacity(strength)).interactive() : .regular.tint(tint.opacity(strength)), in: shape)
            .shadow(color: Palette.shadow.opacity(strength > 0.7 ? 0 : 0.22), radius: 14, y: 6)
    }
}

/// Soft cream → faint mint paper behind everything.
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
