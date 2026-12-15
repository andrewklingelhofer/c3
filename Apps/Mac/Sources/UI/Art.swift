import AppKit
import ImageIO
import SwiftUI

// MARK: - Loading

/// Pre-rendered 3D art bundled from Apps/Shared/Art. Decoded once (downsampled) and cached.
/// Anything missing falls back to a symbol placeholder, so the UI never depends on the files existing.
enum Art {
    static let hero = "brand-pebbles"  // the user's pebbles image (cream background = app background)
    static let orb = "art-orb"
    static let orbLive = "art-orb-live"
    static let screen = "art-screen"
    static let cursor = "art-cursor"
    static let mic = "art-mic"
    static let check = "art-check"
    static let phone = "art-phone"
    static let appIcon = "art-appicon"

    /// Longest edge to decode at. Plenty for 2× displays at the sizes the UI uses.
    private static let maxPixels: [String: Int] = [hero: 1400, phone: 1100]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: CGImage] = [:]
    nonisolated(unsafe) private static var missing: Set<String> = []

    static func cgImage(_ name: String) -> CGImage? {
        let hit: (CGImage?, Bool) = lock.withLock { (cache[name], missing.contains(name)) }
        if let image = hit.0 { return image }
        if hit.1 { return nil }
        let image = decode(name)
        lock.withLock {
            if let image { cache[name] = image } else { missing.insert(name) }
        }
        return image
    }

    /// Decode everything off the main thread at launch so the first window never waits on PNG decoding.
    static func prewarm() {
        DispatchQueue.global(qos: .userInitiated).async {
            for name in [hero, orb, orbLive, screen, cursor, mic, check, phone] { _ = cgImage(name) }
            _ = phoneScreen
        }
    }

    private static func decode(_ name: String) -> CGImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels[name] ?? 512,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The phone render's screen, normalized with a top-left origin (from art-phone.json).
    static let phoneScreen: CGRect = {
        struct R: Decodable { var x, y, w, h: CGFloat }
        guard let url = Bundle.main.url(forResource: phone, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let r = try? JSONDecoder().decode(R.self, from: data) else {
            return CGRect(x: 0.075, y: 0.03, width: 0.85, height: 0.94)
        }
        return CGRect(x: r.x, y: r.y, width: r.w, height: r.h)
    }()
}

// MARK: - Static art

/// A still piece of art, or a glassy symbol placeholder when the file isn't there.
struct ArtImage: View {
    var name: String
    var symbol: String
    var tint: Color = Theme.accent

    var body: some View {
        if let image = Art.cgImage(name) {
            Image(decorative: image, scale: 2)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            ArtPlaceholder(symbol: symbol, tint: tint)
        }
    }
}

struct ArtPlaceholder: View {
    var symbol: String
    var tint: Color

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height, 180)
            ZStack {
                Circle().fill(tint.opacity(0.18))
                Image(systemName: symbol)
                    .font(.system(size: side * 0.36, weight: .medium))
                    .foregroundStyle(tint)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Phone with a code on its screen

/// The phone render with the pairing QR (or a check once paired) placed on its screen.
/// Falls back to a simple drawn phone when the render isn't bundled.
struct PhoneArt: View {
    var qr: CGImage?
    var paired: Bool

    var body: some View {
        screenContent(side: 196)
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.white))
            .shadow(color: Theme.shadow.opacity(0.22), radius: 24, y: 10)
    }

    @ViewBuilder
    private func screenContent(side: CGFloat) -> some View {
        ZStack {
            if paired {
                ArtPlaceholder(symbol: "checkmark", tint: Theme.sageDeep)
                    .frame(width: side * 0.6, height: side * 0.6)
            } else if let qr {
                Image(decorative: qr, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: side, height: side)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .transition(.opacity)
        .animation(Theme.fade, value: paired)
        .animation(Theme.fade, value: qr == nil)
    }
}
