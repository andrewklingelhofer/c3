import CryptoKit
import Foundation
import Security
import TetherCore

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
        devices = Self.loadDevices()
    }

    // MARK: Invites

    func makeInvite(port: UInt16, addresses: [String], tunnelURL: String?) -> PairingInvite {
        let id = TetherCrypto.randomBytes(8).base64URLEncoded
        let token = TetherCrypto.randomBytes(32)
        lock.withLock {
            invites = invites.filter { $0.value.expires > Date() }
            invites[id] = Invite(token: token, expires: Date().addingTimeInterval(TetherConstants.pairingInviteLifetime))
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

    private static var devicesURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Otoni", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("paired-devices.json")
    }

    private static func loadDevices() -> [String: PairedDevice] {
        guard let data = try? Data(contentsOf: devicesURL),
              let list = try? JSONDecoder().decode([PairedDevice].self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    private func persist() {
        let list = lock.withLock { Array(devices.values) }
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: Self.devicesURL, options: .atomic)
        }
        DispatchQueue.main.async { self.onDevicesChanged?() }
    }

    /// Private key lives in the login Keychain. Public keys of paired devices are not secret.
    private static func loadOrCreateKey() -> Curve25519.KeyAgreement.PrivateKey {
        let data = KeychainKey.loadOrCreate(service: "dev.tether.host-key", account: "x25519", label: "Otoni host identity") {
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
}
