import Foundation

/// "Sign-in" without a server: the Mac and iPhone share a tiny iCloud key-value store,
/// so anything signed in to the same Apple ID can find and trust each other.
///
/// - The Mac publishes where it can be reached (LAN, Tailscale, current Cloudflare tunnel URL) and its public key.
/// - Each phone publishes its public key. The Mac trusts phones listed here like QR-paired ones.
///
/// Requires the `com.apple.developer.ubiquity-kvstore-identifier` entitlement (paid team). Without it,
/// `NSUbiquitousKeyValueStore` silently acts as a local store and QR pairing is the only way in.
public struct CloudHostRecord: Codable, Equatable, Sendable {
    public var hostId: String
    public var name: String
    public var publicKey: Data
    public var port: UInt16
    public var addresses: [String]
    public var tunnelURL: String?
    /// Relay base URL + self-certifying relay host ID, and a relay ticket per iCloud device ID.
    public var relayURL: String?
    public var relayHostId: String?
    public var relayTickets: [String: String]?
    public var updatedAt: Date

    public init(hostId: String, name: String, publicKey: Data, port: UInt16, addresses: [String], tunnelURL: String?,
                relayURL: String? = nil, relayHostId: String? = nil, relayTickets: [String: String]? = nil, updatedAt: Date = Date()) {
        self.hostId = hostId
        self.name = name
        self.publicKey = publicKey
        self.port = port
        self.addresses = addresses
        self.tunnelURL = tunnelURL
        self.relayURL = relayURL
        self.relayHostId = relayHostId
        self.relayTickets = relayTickets
        self.updatedAt = updatedAt
    }
}

public struct CloudDeviceRecord: Codable, Equatable, Sendable {
    public var deviceId: String
    public var name: String
    public var publicKey: Data
    public var updatedAt: Date

    public init(deviceId: String, name: String, publicKey: Data, updatedAt: Date = Date()) {
        self.deviceId = deviceId
        self.name = name
        self.publicKey = publicKey
        self.updatedAt = updatedAt
    }
}

public final class CloudDirectory: @unchecked Sendable {
    public static let shared = CloudDirectory()

    private let store = NSUbiquitousKeyValueStore.default
    private var observers: [UUID: () -> Void] = [:]
    private let lock = NSLock()

    /// Whether this build was signed with the iCloud entitlement (set via Info.plist from the build settings).
    public static var isEnabled: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "TetherICloudEnabled") as? String).map { $0 == "YES" } ?? false
    }

    /// True when the user is signed in to iCloud on this device.
    public static var isSignedIn: Bool { FileManager.default.ubiquityIdentityToken != nil }

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { [weak self] _ in self?.notify() }
        store.synchronize()
    }

    @discardableResult
    public func observe(_ handler: @escaping () -> Void) -> UUID {
        let id = UUID()
        lock.withLock { observers[id] = handler }
        return id
    }

    public func refresh() { store.synchronize() }

    // MARK: Hosts

    public func publish(_ host: CloudHostRecord) {
        guard let data = try? TetherCoding.encode(host) else { return }
        let key = "h.\(host.hostId)"
        // Avoid churning iCloud when nothing changed except the timestamp.
        if let old = store.data(forKey: key), var prev = try? TetherCoding.decode(CloudHostRecord.self, from: old) {
            prev.updatedAt = host.updatedAt
            if prev == host { return }
        }
        store.set(data, forKey: key)
        store.synchronize()
    }

    public func hosts() -> [CloudHostRecord] { records(prefix: "h.") }

    // MARK: Devices

    public func publish(_ device: CloudDeviceRecord) {
        guard let data = try? TetherCoding.encode(device) else { return }
        let key = "d.\(device.deviceId)"
        if let old = store.data(forKey: key), let prev = try? TetherCoding.decode(CloudDeviceRecord.self, from: old),
           prev.publicKey == device.publicKey, prev.name == device.name { return }
        store.set(data, forKey: key)
        store.synchronize()
    }

    public func devices() -> [CloudDeviceRecord] { records(prefix: "d.") }

    public func device(_ id: String) -> CloudDeviceRecord? {
        store.data(forKey: "d.\(id)").flatMap { try? TetherCoding.decode(CloudDeviceRecord.self, from: $0) }
    }

    public func removeDevice(_ id: String) {
        store.removeObject(forKey: "d.\(id)")
        store.synchronize()
    }

    // MARK: Private

    private func records<T: Decodable>(prefix: String) -> [T] {
        store.dictionaryRepresentation
            .filter { $0.key.hasPrefix(prefix) }
            .compactMap { ($0.value as? Data).flatMap { try? TetherCoding.decode(T.self, from: $0) } }
    }

    private func notify() {
        let hs = lock.withLock { Array(observers.values) }
        hs.forEach { $0() }
    }
}
