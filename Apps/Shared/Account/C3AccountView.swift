import AuthenticationServices
import CryptoKit
import Security
import SwiftUI

// The account identifies the waitlist member. It grants no access to a paired computer.
struct C3AccountView: View {
    @Environment(\.webAuthenticationSession) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var account: Account?
    @State private var busy = false
    @State private var message: String?
    @State private var hasSession = false

    private struct Account: Decodable {
        let email: String
        let position: Int?
        let status: String?
    }
    private struct Grant: Decodable { let token: String }
    private enum AuthError: Error { case invalid, expired, storage }
    private static let origin = AccountStore.origin
    private static let scheme = AccountStore.callbackScheme

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text("C3 account").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }
            }
            if let account {
                Text(verbatim: account.email).textSelection(.enabled)
                if let number = account.position {
                    Text("You’re #\(number) on the waitlist").font(.headline)
                } else if account.status == "invited" {
                    Text("You’re invited. Check your email.")
                }
            }
            if hasSession {
                if account == nil {
                    Button("Retry") { Task { await refresh() } }.disabled(busy)
                }
                Button("Sign out") { Task { await signOut() } }
                    .buttonStyle(.bordered)
                    .disabled(busy)
            } else if !busy {
                Text("Join the beta or see your spot in line. Pairing your Mac is separate.")
                    .foregroundStyle(.secondary)
                ForEach(["Apple", "Google"], id: \.self) { provider in
                    Button {
                        busy = true
                        Task { await signIn(provider.lowercased()) }
                    } label: {
                        HStack {
                            if provider == "Apple" { Image(systemName: "apple.logo") }
                            Text("Continue with \(provider)").fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(provider == "Apple" ? Color.black : Color.secondary.opacity(0.14), in: Capsule())
                        .foregroundStyle(provider == "Apple" ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            if busy { ProgressView().controlSize(.small) }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            HStack(spacing: 18) {
                if let origin = Self.origin {
                    Link("Privacy", destination: origin.appendingPathComponent("privacy-policy"))
                    Link("Terms", destination: origin.appendingPathComponent("terms-and-conditions"))
                    Link("Support", destination: origin.appendingPathComponent("support"))
                }
            }
            .font(.callout)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: 410)
        .preferredColorScheme(.light)
        .task { await refresh() }
    }

    private func signIn(_ provider: String) async {
        defer { busy = false }
        message = nil
        do {
            let state = try Self.random()
            let verifier = try Self.random()
            let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
            guard let origin = Self.origin else { throw AuthError.invalid }
            let start = origin.appendingPathComponent("api/native/start").appending(queryItems: [
                .init(name: "provider", value: provider), .init(name: "state", value: state),
                .init(name: "challenge", value: challenge)
            ])
            let result = try await browser.authenticate(using: start, callback: .customScheme(Self.scheme),
                                                        preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
            let items = URLComponents(url: result, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard result.scheme == Self.scheme, result.host == "callback",
                  items.first(where: { $0.name == "state" })?.value == state,
                  let code = items.first(where: { $0.name == "code" })?.value else { throw AuthError.invalid }
            let data = try await Self.request("exchange", method: "POST", body: ["code": code, "verifier": verifier])
            let grant = try JSONDecoder().decode(Grant.self, from: data)
            try AccountKeychain.save(grant.token)
            await refresh()
            // Same Keychain item as AccountStore: let the app pick up the new session now, not at its next check.
            await AccountStore.shared.refresh()
        } catch ASWebAuthenticationSessionError.canceledLogin {
            return
        } catch AuthError.storage {
            message = "Couldn’t save your session in Keychain. Unlock your device and try again."
        } catch {
            message = "Sign-in didn’t finish. Please try again."
        }
    }

    private func refresh() async {
        busy = true
        defer { busy = false }
        message = nil
        do {
            guard let token = try AccountKeychain.load() else { hasSession = false; account = nil; return }
            hasSession = true
            let data = try await Self.request("account", method: "GET", token: token)
            account = try JSONDecoder().decode(Account.self, from: data)
        } catch AuthError.expired {
            try? AccountKeychain.remove()
            hasSession = false
            account = nil
            message = "Your session expired. Please sign in again."
        } catch {
            message = "Couldn’t load your account. Check your connection and try again."
        }
    }

    /// One sign-out for the whole app: AccountStore drops the local session even if the account server can't be reached.
    private func signOut() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await AccountStore.shared.signOut()
        hasSession = (try? AccountStore.hasStoredSession()) ?? true
        account = nil
        message = hasSession ? "Couldn’t remove your session from Keychain. Unlock your device and try again." : nil
    }

    private static func request(_ path: String, method: String, token: String? = nil,
                                body: [String: String]? = nil) async throws -> Data {
        guard let origin else { throw AuthError.invalid }
        var request = URLRequest(url: origin.appendingPathComponent("api/native/\(path)"))
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AuthError.invalid }
        if http.statusCode == 401 { throw AuthError.expired }
        guard (200..<300).contains(http.statusCode) else { throw AuthError.invalid }
        return data
    }

    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw AuthError.invalid }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private enum AccountKeychain {
        static var key: [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: AccountStore.keychainService,
             kSecAttrAccount as String: "session"]
        }
        static func load() throws -> String? {
            var query = key
            query[kSecReturnData as String] = true
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = item as? Data,
                  let token = String(data: data, encoding: .utf8) else { throw AuthError.storage }
            return token
        }
        static func save(_ token: String) throws {
            let values: [String: Any] = [
                kSecValueData as String: Data(token.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let status = SecItemUpdate(key as CFDictionary, values as CFDictionary)
            if status == errSecItemNotFound {
                guard SecItemAdd(key.merging(values) { _, new in new } as CFDictionary, nil) == errSecSuccess
                else { throw AuthError.storage }
            } else if status != errSecSuccess { throw AuthError.storage }
        }
        static func remove() throws {
            let status = SecItemDelete(key as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw AuthError.storage }
        }
    }
}
