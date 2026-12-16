import Foundation

/// DEBUG-only screenshots without a Mac: launch with `-C3Preview empty|session|fullscreen`.
/// Release builds always report `.off`.
enum PreviewState: String {
    case off, empty, session, fullscreen

    static let current: PreviewState = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-C3Preview"), i + 1 < args.count, let p = PreviewState(rawValue: args[i + 1]) { return p }
        #endif
        return .off
    }()

    var fakesSession: Bool { self != .off && self != .empty }

    #if DEBUG
    /// A paired-looking host that never connects (decoded so no real invite is needed).
    @MainActor static func fakeHost() -> PairedHost? {
        let json = #"{"id":"preview","name":"MacBook Pro","publicKey":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=","port":1,"addresses":[],"pairedAt":0}"#
        return try? JSONDecoder().decode(PairedHost.self, from: Data(json.utf8))
    }
    #endif
}
