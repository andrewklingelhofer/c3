import Combine
import CryptoKit
import Foundation
import Security
import OtoniCore
import UIKit

/// A Mac this phone has paired with.
struct PairedHost: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var publicKey: Data
    var port: UInt16
    var addresses: [String]
    var pairedAt: Date
    /// Set until the first successful connection consumes the one-time invite.
    var pendingInviteId: String?
    var pendingToken: Data?

    init(invite: PairingInvite) {
        id = invite.hostId
        name = invite.hostName
        publicKey = invite.hostPublicKey
        port = invite.port
        addresses = invite.addresses
        pairedAt = Date()
        pendingInviteId = invite.inviteId
        pendingToken = invite.token
    }

}

@MainActor
final class ClientIdentity: ObservableObject {
    @Published private(set) var hosts: [PairedHost] = []
    let deviceId: String
    let privateKey: Curve25519.KeyAgreement.PrivateKey
    var deviceName: String { UIDevice.current.name }

    // Keep unconsumed pairing tokens in memory only. Only an authenticated Mac is saved.
    private let hostsKey = "directHosts"

    init() {
        let d = UserDefaults.standard
        if let id = d.string(forKey: "deviceId") {
            deviceId = id
        } else {
            deviceId = UUID().uuidString.lowercased()
            d.set(deviceId, forKey: "deviceId")
        }
        privateKey = Self.loadOrCreateKey()
        if let data = d.data(forKey: hostsKey), let list = try? JSONDecoder().decode([PairedHost].self, from: data) {
            hosts = list
        }
    }

    func update(_ host: PairedHost) {
        guard host.pendingToken == nil, host.pendingInviteId == nil else { return }
        hosts.removeAll { $0.id == host.id }
        hosts.insert(host, at: 0)
        save()
    }

    func remove(_ id: String) {
        hosts.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(hosts) {
            UserDefaults.standard.set(data, forKey: hostsKey)
        }
    }

    private static func loadOrCreateKey() -> Curve25519.KeyAgreement.PrivateKey {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.andrewklingelhofer.c3direct.device-key",
            kSecAttrAccount as String: "x25519",
        ]
        var q = base
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecSuccess, let data = out as? Data,
           let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data) {
            return key
        }
        let key = Curve25519.KeyAgreement.PrivateKey()
        var add = base
        add[kSecValueData as String] = key.rawRepresentation
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if status == errSecItemNotFound { SecItemAdd(add as CFDictionary, nil) }
        return key
    }
}
