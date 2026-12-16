import SwiftUI
import UIKit

enum Brand {
    @MainActor static let mark: UIImage? = UIImage(named: "brand-mark")
}

struct BrandMark: View {
    var body: some View {
        if let img = Brand.mark {
            Image(uiImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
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
