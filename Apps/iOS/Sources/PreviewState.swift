import Foundation

/// DEBUG-only screenshots without a Mac: launch with `-OtoniPreview empty|session|listening|connecting|working|fullscreen`.
/// Release builds always report `.off`.
enum PreviewState: String {
    case off, empty, session, listening, connecting, working, fullscreen

    static let current: PreviewState = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-OtoniPreview"), i + 1 < args.count, let p = PreviewState(rawValue: args[i + 1]) { return p }
        #endif
        return .off
    }()

    /// `-OtoniOnboarding 1|2|connected` forces onboarding at that step (1 = mic, 2 = connect; DEBUG only).
    static let onboardingArg: String? = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-OtoniOnboarding"), i + 1 < args.count { return args[i + 1] }
        #endif
        return nil
    }()

    /// Zero-based forced step, or nil when onboarding isn't forced.
    static var onboardingStep: Int? {
        guard let a = onboardingArg else { return nil }
        if a == "connected" { return 1 }
        return max(0, min(1, (Int(a) ?? 1) - 1))
    }

    static var onboardingConnected: Bool { onboardingArg == "connected" }

    /// The voice bar is expanded (streaming) in this preview.
    var expandedVoice: Bool { self == .listening || self == .connecting || self == .working || self == .fullscreen }

    /// Pretend there is a live Mac with Skydive talking.
    var fakesSession: Bool { self != .off && self != .empty }

    static let captions = [
        "Opening Safari and searching flights to Tokyo.",
        "Found three nonstop options under $900.",
        "Want me to book the 11:40 on Friday?",
    ]

    #if DEBUG
    /// A paired-looking host that never connects (decoded so no real invite is needed).
    @MainActor static func fakeHost() -> PairedHost? {
        let json = #"{"id":"preview","name":"MacBook Pro","publicKey":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=","port":1,"addresses":[],"pairedAt":0}"#
        return try? JSONDecoder().decode(PairedHost.self, from: Data(json.utf8))
    }
    #endif
}
