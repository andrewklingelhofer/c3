import AppKit
import ApplicationServices
import CoreImage.CIFilterBuiltins
import Foundation
import IOKit.pwr_mgt
import OtoniCore

// MARK: - Permissions

enum Permissions {
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    static func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        }
    }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opts) {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        }
    }

    static var current: HostPermissions { .init(screenRecording: screenRecording, accessibility: accessibility) }

    private static func open(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }
}

// MARK: - Keep awake

/// Holds an IOKit power assertion. The Mac must stay awake to be reachable remotely.
final class PowerAssertion {
    private var id: IOPMAssertionID = 0
    private(set) var isHeld = false

    func hold(_ type: String, reason: String) {
        guard !isHeld else { return }
        isHeld = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id) == kIOReturnSuccess
    }

    func release() {
        guard isHeld else { return }
        IOPMAssertionRelease(id)
        isHeld = false
    }

    deinit { release() }
}

// MARK: - Network addresses

enum NetworkAddresses {
    /// Read numeric addresses directly from the network interfaces, including the
    /// Tailscale VPN. No command-line helper or DNS lookup is needed.
    static func pairingAddresses() -> [String] {
        var result: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  (ifa.ifa_flags & UInt32(IFF_UP)) != 0, (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            guard let route = DirectRoute(ip), !result.contains(ip) else { continue }
            // Ignore unrelated private bridge and VPN interfaces on the Mac.
            if route == .tailscale || String(cString: ifa.ifa_name).hasPrefix("en") {
                result.append(ip)
            }
        }
        return Array(result.prefix(16))
    }
}

// MARK: - QR

enum QRCode {
    static func image(for string: String, size: CGFloat = 280) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(string.utf8)
        f.correctionLevel = "M"
        guard let output = f.outputImage else { return nil }
        let scale = size / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}
