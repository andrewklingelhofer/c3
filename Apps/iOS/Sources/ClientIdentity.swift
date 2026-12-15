import CryptoKit
import Foundation
import Security
import TetherCore
import UIKit

/// A Mac this phone has paired with.
struct PairedHost: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var publicKey: Data
    var port: UInt16
    var addresses: [String]
    /// Current Cloudflare quick-tunnel URL (changes when the Mac restarts the tunnel; kept fresh via iCloud).
    var tunnelURL: String?
    /// Relay (Cloudflare Worker) access: base URL, self-certifying host ID, and this phone's host-signed ticket.
    var relayURL: String?
    var relayHostId: String?
    var relayTicket: String?
    var pairedAt: Date
    var viaICloud: Bool?
    /// Set until the first successful connection consumes the one-time invite.
    var pendingInviteId: String?
    var pendingToken: Data?

    init(invite: PairingInvite) {
        id = invite.hostId
        name = invite.hostName
        publicKey = invite.hostPublicKey
        port = invite.port
        addresses = invite.addresses
        tunnelURL = invite.tunnelURL
        pairedAt = Date()
        pendingInviteId = invite.inviteId
        pendingToken = invite.token
    }

    init(cloud r: CloudHostRecord) {
        id = r.hostId
        name = r.name
        publicKey = r.publicKey
        port = r.port
        addresses = r.addresses
        tunnelURL = r.tunnelURL
        relayURL = r.relayURL
        relayHostId = r.relayHostId
        pairedAt = r.updatedAt
        viaICloud = true
    }
}

@MainActor
final class ClientIdentity: ObservableObject {
    @Published private(set) var hosts: [PairedHost] = []
    let deviceId: String
    let privateKey: Curve25519.KeyAgreement.PrivateKey
    var deviceName: String { UIDevice.current.name }

    private let hostsKey = "pairedHosts"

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
        if CloudDirectory.isEnabled {
            CloudDirectory.shared.publish(CloudDeviceRecord(deviceId: deviceId, name: deviceName, publicKey: privateKey.publicKey.rawRepresentation))
            CloudDirectory.shared.observe { [weak self] in Task { @MainActor in self?.mergeCloudHosts() } }
            mergeCloudHosts()
        }
    }

    /// Macs signed in to the same Apple ID appear automatically, with their latest addresses and tunnel URL.
    func mergeCloudHosts() {
        guard CloudDirectory.isEnabled else { return }
        CloudDirectory.shared.refresh()
        var changed = false
        for r in CloudDirectory.shared.hosts() {
            if let i = hosts.firstIndex(where: { $0.id == r.hostId }) {
                var h = hosts[i]
                h.name = r.name
                h.publicKey = r.publicKey
                h.port = r.port
                h.addresses = r.addresses
                h.tunnelURL = r.tunnelURL
                h.relayURL = r.relayURL ?? h.relayURL
                h.relayHostId = r.relayHostId ?? h.relayHostId
                if let t = r.relayTickets?[deviceId] { h.relayTicket = t }
                if h != hosts[i] { hosts[i] = h; changed = true }
            } else if !forgotten.contains(r.hostId) {
                var h = PairedHost(cloud: r)
                h.relayTicket = r.relayTickets?[deviceId]
                hosts.append(h)
                changed = true
            }
        }
        if changed { save() }
    }

    private var forgotten: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "forgottenHosts") ?? []) }

    @discardableResult
    func add(_ invite: PairingInvite) -> PairedHost {
        let host = PairedHost(invite: invite)
        UserDefaults.standard.set(Array(forgotten.subtracting([host.id])), forKey: "forgottenHosts")
        hosts.removeAll { $0.id == host.id }
        hosts.insert(host, at: 0)
        save()
        return host
    }

    func update(_ host: PairedHost) {
        guard let i = hosts.firstIndex(where: { $0.id == host.id }) else { return }
        hosts[i] = host
        save()
    }

    func remove(_ id: String) {
        hosts.removeAll { $0.id == id }
        UserDefaults.standard.set(Array(forgotten.union([id])), forKey: "forgottenHosts")
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(hosts) { UserDefaults.standard.set(data, forKey: hostsKey) }
    }

    private static func loadOrCreateKey() -> Curve25519.KeyAgreement.PrivateKey {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.tether.device-key",
            kSecAttrAccount as String: "x25519",
        ]
        var q = base
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
           let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data) {
            return key
        }
        let key = Curve25519.KeyAgreement.PrivateKey()
        var add = base
        add[kSecValueData as String] = key.rawRepresentation
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemDelete(base as CFDictionary)
        SecItemAdd(add as CFDictionary, nil)
        return key
    }
}
