import CryptoKit
import Foundation
import Security
import OtoniCore

/// The host's long-lived identity plus the list of paired devices and outstanding invites.
final class HostIdentity: HostTrustStore {
    struct PairedDevice: Codable, Identifiable, Equatable {
        var id: String
        var name: String
        var publicKey: Data
        var pairedAt: Date
        var lastSeen: Date?
    }

    private struct Invite {
        var token: Data
        var expires: Date
    }

    let hostId: String
    let privateKey: Curve25519.KeyAgreement.PrivateKey
    var hostName: String { Host.current().localizedName ?? "Mac" }

    private(set) var devices: [String: PairedDevice] = [:]
    private var invites: [String: Invite] = [:]
    private let lock = NSLock()
    /// False when the stored list couldn't be read this launch: never overwrite it with a partial list.
    private let canPersist: Bool
    var onDevicesChanged: (() -> Void)?

    init() {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: "hostId") {
            hostId = id
        } else {
            hostId = UUID().uuidString.lowercased()
            defaults.set(hostId, forKey: "hostId")
        }
        privateKey = Self.loadOrCreateKey()
        let loaded = Self.loadDevices()
        devices = loaded ?? [:]
        canPersist = loaded != nil
    }

    // MARK: Invites

    func makeInvite(port: UInt16, addresses: [String], tunnelURL: String?) -> PairingInvite {
        let id = OtoniCrypto.randomBytes(8).base64URLEncoded
        let token = OtoniCrypto.randomBytes(32)
        lock.withLock {
            invites = invites.filter { $0.value.expires > Date() }
            invites[id] = Invite(token: token, expires: Date().addingTimeInterval(OtoniConstants.pairingInviteLifetime))
        }
        return PairingInvite(hostId: hostId, hostName: hostName, hostPublicKey: privateKey.publicKey.rawRepresentation,
                             inviteId: id, token: token, port: port, addresses: addresses, tunnelURL: tunnelURL)
    }

    func cancelInvites() { lock.withLock { invites.removeAll() } }

    // MARK: HostTrustStore

    /// QR-paired devices first, then phones signed in to the same iCloud account.
    func publicKey(forDevice deviceId: String) -> Data? {
        if let pk = lock.withLock({ devices[deviceId]?.publicKey }) { return pk }
        guard CloudDirectory.isEnabled, !removedCloudDevices.contains(deviceId) else { return nil }
        return CloudDirectory.shared.device(deviceId)?.publicKey
    }

    /// Phones known through iCloud (same Apple ID), excluding ones also paired by QR.
    var cloudDevices: [CloudDeviceRecord] {
        guard CloudDirectory.isEnabled else { return [] }
        let local = lock.withLock { Set(devices.keys) }
        return CloudDirectory.shared.devices().filter { !local.contains($0.deviceId) && !removedCloudDevices.contains($0.deviceId) }
    }

    private var removedCloudDevices: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "removedCloudDevices") ?? [])
    }

    func inviteToken(id: String) -> Data? {
        lock.withLock {
            guard let inv = invites[id], inv.expires > Date() else { return nil }
            return inv.token
        }
    }

    func consumeInvite(id: String) { lock.withLock { invites[id] = nil } }

    func trust(deviceId: String, deviceName: String, publicKey: Data) {
        lock.withLock {
            devices[deviceId] = PairedDevice(id: deviceId, name: deviceName, publicKey: publicKey, pairedAt: Date())
        }
        persist()
    }

    func markSeen(_ deviceId: String) {
        lock.withLock { devices[deviceId]?.lastSeen = Date() }
        persist()
    }

    func remove(_ deviceId: String) {
        lock.withLock { devices[deviceId] = nil }
        if CloudDirectory.isEnabled, CloudDirectory.shared.device(deviceId) != nil {
            // Block it locally; the phone may re-publish itself to iCloud.
            UserDefaults.standard.set(Array(removedCloudDevices.union([deviceId])), forKey: "removedCloudDevices")
        }
        persist()
    }

    // MARK: Persistence

    /// Pinned device keys decide who may control this Mac, so they live in the login Keychain rather than a
    /// file any process running as this user could rewrite.
    private static let devicesService = "dev.otoni.paired-devices"
    private static let devicesAccount = "devices"

    /// Where builds before the Keychain move kept the list. Migrated once, then deleted.
    private static var legacyDevicesURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Otoni", isDirectory: true)
            .appendingPathComponent("paired-devices.json")
    }

    /// nil when the Keychain can't be read right now (as opposed to holding nothing yet).
    private static func loadDevices() -> [String: PairedDevice]? {
        let list: [PairedDevice]
        switch KeychainKey.read(service: devicesService, account: devicesAccount) {
        case .found(let data):
            guard let decoded = try? JSONDecoder().decode([PairedDevice].self, from: data) else {
                NSLog("Otoni: the paired-devices list in the Keychain is unreadable; starting empty")
                return [:]
            }
            list = decoded
        case .notFound:
            list = migrateLegacyDevices()
        case .failed(let status):
            NSLog("Otoni: couldn't read paired devices from the Keychain (\(status)); not saving changes this launch")
            return nil
        }
        return Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// One-time move of paired-devices.json into the Keychain. The file is deleted only once the Keychain has it.
    private static func migrateLegacyDevices() -> [PairedDevice] {
        let url = legacyDevicesURL
        guard let data = try? Data(contentsOf: url) else { return [] }
        guard let list = try? JSONDecoder().decode([PairedDevice].self, from: data) else { return [] }
        if KeychainKey.write(data, service: devicesService, account: devicesAccount, label: "Otoni paired devices") {
            try? FileManager.default.removeItem(at: url)
        }
        return list
    }

    private func persist() {
        if canPersist {
            let list = lock.withLock { Array(devices.values) }
            if let data = try? JSONEncoder().encode(list) {
                KeychainKey.write(data, service: Self.devicesService, account: Self.devicesAccount, label: "Otoni paired devices")
            }
        }
        DispatchQueue.main.async { self.onDevicesChanged?() }
    }

    /// Private key lives in the login Keychain.
    private static func loadOrCreateKey() -> Curve25519.KeyAgreement.PrivateKey {
        let data = KeychainKey.loadOrCreate(service: "dev.otoni.host-key", account: "x25519", label: "Otoni host identity") {
            Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        }
        return (try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)) ?? Curve25519.KeyAgreement.PrivateKey()
    }
}

/// Long-lived identity keys in the login Keychain.
///
/// A new key is created *only* when none exists. Any other Keychain error (a denied access prompt after
/// a re-signed build, a locked keychain) must never replace the stored key: that would unpair every phone
/// and invalidate every relay ticket. In that case Otoni retries, then runs this launch with a temporary
/// key and leaves the real one alone, so the next launch picks it up again.
enum KeychainKey {
    static func loadOrCreate(service: String, account: String, label: String, make: () -> Data) -> Data {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        var query = base
        query[kSecReturnData as String] = true
        var status = errSecSuccess
        for attempt in 0..<3 {
            var out: CFTypeRef?
            status = SecItemCopyMatching(query as CFDictionary, &out)
            if status == errSecSuccess, let data = out as? Data { return data }
            if status == errSecItemNotFound { break }
            if attempt < 2 { usleep(200_000) }
        }
        let fresh = make()
        guard status == errSecItemNotFound else {
            NSLog("Otoni: couldn't read \(label) from the Keychain (\(status)); using a temporary key this launch")
            return fresh
        }
        var add = base
        add[kSecValueData as String] = fresh
        add[kSecAttrLabel as String] = label
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let st = SecItemAdd(add as CFDictionary, nil)
        if st != errSecSuccess { NSLog("Otoni: couldn't save \(label) to the Keychain (\(st))") }
        return fresh
    }

    enum ReadResult {
        case found(Data)
        case notFound
        case failed(OSStatus)
    }

    /// Reads a generic-password item, retrying transient errors like `loadOrCreate` does.
    static func read(service: String, account: String) -> ReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var status = errSecSuccess
        for attempt in 0..<3 {
            var out: CFTypeRef?
            status = SecItemCopyMatching(query as CFDictionary, &out)
            if status == errSecSuccess, let data = out as? Data { return .found(data) }
            if status == errSecItemNotFound { return .notFound }
            if attempt < 2 { usleep(200_000) }
        }
        return .failed(status)
    }

    /// Creates or replaces a generic-password item. Returns whether it was saved.
    @discardableResult
    static func write(_ data: Data, service: String, account: String, label: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        var status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = label
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status != errSecSuccess { NSLog("Otoni: couldn't save \(label) to the Keychain (\(status))") }
        return status == errSecSuccess
    }
}
