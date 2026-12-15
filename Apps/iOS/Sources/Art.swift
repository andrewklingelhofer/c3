import SwiftUI
import UIKit

/// The only artwork: the brand image of stacked matte pebbles (Apps/Shared/Art/brand-pebbles.png).
/// Its cream background matches the app's, so it blends in.
enum Brand {
    @MainActor static let pebbles: UIImage? = UIImage(named: "brand-pebbles")
}

struct BrandPebbles: View {
    var body: some View {
        if let img = Brand.pebbles {
            Image(uiImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                // Feather the square's edges into the backdrop gradient.
                .mask(EllipticalGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                         center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                .accessibilityHidden(true)
        }
    }
}

/// An SF Symbol in a small soft circle. The app's only other "graphics".
struct SymbolBadge: View {
    enum Tone { case mint, sage }
    var symbol: String
    var tone: Tone = .sage
    var size: CGFloat = 64

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.4, weight: .medium, design: .rounded))
            .foregroundStyle(Palette.sageDeep)
            .frame(width: size, height: size)
            .background(Circle().fill(tone == .mint ? Palette.mint : Palette.sage.opacity(0.2)))
            .contentTransition(.opacity)
            .accessibilityHidden(true)
    }
}
