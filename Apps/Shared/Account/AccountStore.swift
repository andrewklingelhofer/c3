import AuthenticationServices
import CryptoKit
import Foundation
import Security
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The otoni.app account that gates the app: you must be signed in AND off the waitlist
/// (status `invited` or `active`) before Otoni does anything.
///
/// Sign-in uses the system web-auth sheet (Apple or Google on otoni.app, PKCE). otoni.app redirects to
/// `otoni-auth://callback?code=…&state=…`, which the sheet hands straight back to the app.
/// The session token lives in the Keychain. If the server can't be reached, a previously approved account
/// keeps working for 14 days.
@MainActor
final class AccountStore: ObservableObject {
    enum State: Equatable {
        case checking
        case signedOut
        case waiting(email: String)
        case approved(email: String)
        case failed(String)
    }

    static let shared = AccountStore()
    static let origin = URL(string: "https://otoni.app")!
    static let callbackScheme = "otoni-auth"
    /// Keychain service for the session token, scoped to this app's bundle ID.
    nonisolated static let keychainService = (Bundle.main.bundleIdentifier ?? "otoni") + ".account"
    private static let offlineGrace: TimeInterval = 14 * 86_400

    /// Whether this build gates the app on an otoni.app account. Set by `OTONI_REQUIRE_ACCOUNT` in
    /// Config/Project.xcconfig: off in Debug, so local builds run with no sign-in or waitlist, on in Release.
    nonisolated static let isRequired: Bool = {
        let value = (Bundle.main.object(forInfoDictionaryKey: "OtoniRequireAccount") as? String ?? "YES").uppercased()
        return !["NO", "0", "FALSE"].contains(value)
    }()

    @Published private(set) var state: State = .checking
    @Published private(set) var busy = false

    var isApproved: Bool { if case .approved = state { return true } else { return false } }
    var email: String? {
        switch state {
        case .waiting(let e), .approved(let e): e
        default: nil
        }
    }

    private init() {
        #if DEBUG
        // Screenshots/tests only: OTONI_ACCOUNT=approved|waiting|signedOut skips the real account.
        if let forced = ProcessInfo.processInfo.environment["OTONI_ACCOUNT"] {
            switch forced {
            case "approved": state = .approved(email: "you@example.com")
            case "waiting": state = .waiting(email: "you@example.com")
            default: state = .signedOut
            }
            debugForced = true
            return
        }
        #endif
        guard Self.isRequired else {
            state = .approved(email: "Local build")
            debugForced = true
            return
        }
        // Start from what we knew last time so an approved user isn't blocked while we re-check.
        if let email = UserDefaults.standard.string(forKey: "accountEmail"), cachedApprovalIsFresh {
            state = .approved(email: email)
        }
        Task { await refresh() }
        // Re-check while running, so a revoked or waitlisted account stops working without a relaunch and
        // the 14-day offline grace really ends. Each check is a server call plus a database query, and the
        // Mac runs all day, so an approved account checks every 6 h; a waiting one every 30 min (to notice
        // an invite); every 2 min while the last check failed; and on coming to the front, at most every 30 min.
        recheckTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if case .failed = self.state { await self.refresh() } else if self.sinceLastCheck > self.recheckInterval { await self.refresh() }
            }
        }
        #if os(macOS)
        let becameActive = NSApplication.didBecomeActiveNotification
        #else
        let becameActive = UIApplication.didBecomeActiveNotification
        #endif
        NotificationCenter.default.addObserver(forName: becameActive, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.sinceLastCheck > 30 * 60 else { return }
                await self.refresh()
            }
        }
    }

    // MARK: Status

    private var debugForced = false
    private var recheckTimer: Timer?
    private var lastCheck = Date.distantPast
    private var sinceLastCheck: TimeInterval { Date().timeIntervalSince(lastCheck) }
    private var recheckInterval: TimeInterval { isApproved ? 6 * 3600 : 30 * 60 }

    func refresh() async {
        if debugForced { return }
        lastCheck = Date()
        let stored: String?
        do {
            stored = try Keychain.load()
        } catch {
            // A Keychain error is not "signed out": keep a recently approved account and try again later.
            if let email = UserDefaults.standard.string(forKey: "accountEmail"), cachedApprovalIsFresh {
                state = .approved(email: email)
            } else {
                state = .failed("Couldn't read your Otoni sign-in from the Keychain.")
            }
            return
        }
        guard let token = stored else {
            setSignedOut()
            return
        }
        do {
            let data = try await Self.request("account", method: "GET", token: token)
            struct Account: Decodable { let email: String; let status: String? }
            let account = try JSONDecoder().decode(Account.self, from: data)
            let approved = account.status == "invited" || account.status == "active"
            UserDefaults.standard.set(account.email, forKey: "accountEmail")
            if approved {
                UserDefaults.standard.set(Date(), forKey: "accountApprovedAt")
                state = .approved(email: account.email)
            } else {
                UserDefaults.standard.removeObject(forKey: "accountApprovedAt")
                state = .waiting(email: account.email)
            }
        } catch Failure.expired {
            try? Keychain.remove()
            setSignedOut()
        } catch {
            // Offline or server trouble: keep a recently approved account working.
            if let email = UserDefaults.standard.string(forKey: "accountEmail"), cachedApprovalIsFresh {
                state = .approved(email: email)
            } else if case .waiting = state {
                // keep showing the waitlist
            } else {
                state = .failed("Couldn't reach otoni.app. Check your connection.")
            }
        }
    }

    private var cachedApprovalIsFresh: Bool {
        // A date in the future (a tampered or clock-skewed value) must not stretch the grace period.
        guard let at = UserDefaults.standard.object(forKey: "accountApprovedAt") as? Date, at <= Date() else { return false }
        return Date().timeIntervalSince(at) < Self.offlineGrace
    }

    private func setSignedOut() {
        UserDefaults.standard.removeObject(forKey: "accountApprovedAt")
        UserDefaults.standard.removeObject(forKey: "accountEmail")
        state = .signedOut
    }

    // MARK: Sign in / out

    /// `provider` is "apple" or "google". Pass the view's `@Environment(\.webAuthenticationSession)`.
    func signIn(_ provider: String, using session: WebAuthenticationSession) async {
        busy = true
        defer { busy = false }
        do {
            let state = try Self.random()
            let verifier = try Self.random()
            let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
            let start = Self.origin.appendingPathComponent("api/native/start").appending(queryItems: [
                .init(name: "provider", value: provider), .init(name: "state", value: state),
                .init(name: "challenge", value: challenge),
            ])
            let result = try await session.authenticate(using: start, callback: .customScheme(Self.callbackScheme),
                                                        preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
            let items = URLComponents(url: result, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard result.scheme == Self.callbackScheme, result.host == "callback",
                  items.first(where: { $0.name == "state" })?.value == state,
                  let code = items.first(where: { $0.name == "code" })?.value else { throw Failure.invalid }
            let data = try await Self.request("exchange", method: "POST", body: ["code": code, "verifier": verifier])
            struct Grant: Decodable { let token: String }
            try Keychain.save(try JSONDecoder().decode(Grant.self, from: data).token)
            await refresh()
        } catch ASWebAuthenticationSessionError.canceledLogin {
            return
        } catch {
            self.state = .failed("Sign-in didn't finish. Please try again.")
        }
    }

    func signOut() async {
        if debugForced { return }
        busy = true
        defer { busy = false }
        if let token = try? Keychain.load() {
            _ = try? await Self.request("account", method: "DELETE", token: token)
        }
        try? Keychain.remove()
        setSignedOut()
    }

    func redeem(_ code: String) async -> String? {
        guard case .waiting = state, !busy else { return nil }
        guard let token = try? Keychain.load() else { setSignedOut(); return nil }
        busy = true
        defer { busy = false }
        do {
            _ = try await Self.request("access/redeem", method: "POST", token: token, body: ["code": code])
            await refresh()
            return isApproved ? nil : "Access updated. Tap Check again to refresh."
        } catch Failure.expired {
            try? Keychain.remove()
            setSignedOut()
            return nil
        } catch Failure.limited {
            return "Too many tries. Wait 10 minutes and try again."
        } catch Failure.invalidCode {
            return "That code is invalid or no longer available."
        } catch {
            return "Couldn’t check your code. Please try again."
        }
    }

    // MARK: Networking

    private enum Failure: Error { case invalid, expired, limited, invalidCode }

    private static func request(_ path: String, method: String, token: String? = nil, body: [String: String]? = nil) async throws -> Data {
        let base = path == "access/redeem" ? "api" : "api/native"
        var request = URLRequest(url: origin.appendingPathComponent("\(base)/\(path)"))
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
        guard let http = response as? HTTPURLResponse else { throw Failure.invalid }
        if http.statusCode == 401 { throw Failure.expired }
        if http.statusCode == 429 { throw Failure.limited }
        if http.statusCode == 400 && path == "access/redeem" { throw Failure.invalidCode }
        guard (200..<300).contains(http.statusCode) else { throw Failure.invalid }
        return data
    }

    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw Failure.invalid }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    nonisolated static func hasStoredSession() throws -> Bool { try Keychain.load() != nil }

    /// Same Keychain item the existing account view uses, so an existing session carries over.
    private enum Keychain {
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
            guard status == errSecSuccess, let data = item as? Data, let token = String(data: data, encoding: .utf8) else {
                throw Failure.invalid
            }
            return token
        }

        static func save(_ token: String) throws {
            let values: [String: Any] = [kSecValueData as String: Data(token.utf8),
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            let status = SecItemUpdate(key as CFDictionary, values as CFDictionary)
            if status == errSecItemNotFound {
                guard SecItemAdd(key.merging(values) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw Failure.invalid }
            } else if status != errSecSuccess {
                throw Failure.invalid
            }
        }

        static func remove() throws {
            let status = SecItemDelete(key as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.invalid }
        }
    }
}

/// The sign-in + waitlist gate shown before anything else, on both Mac and iPhone.
/// Calm cream style: pebbles, one title, Apple/Google buttons.
struct AccountGateView: View {
    @ObservedObject var account = AccountStore.shared
    @Environment(\.webAuthenticationSession) private var webAuth

    private static let ink = Color(red: 0x2F / 255, green: 0x3A / 255, blue: 0x2F / 255)
    private static let secondary = Color(red: 0x6E / 255, green: 0x74 / 255, blue: 0x68 / 255)
    private static let sageDeep = Color(red: 0x6F / 255, green: 0x80 / 255, blue: 0x60 / 255)

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            Self.pebbles
                .frame(width: 220, height: 180)
            VStack(spacing: 8) {
                Text(title).font(.system(size: 28, weight: .semibold, design: .rounded)).foregroundStyle(Self.ink)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 15)).foregroundStyle(Self.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 24)
            Spacer(minLength: 0)
            actions
                .frame(maxWidth: 340)
            HStack(spacing: 18) {
                Link("Privacy", destination: AccountStore.origin.appendingPathComponent("privacy-policy"))
                Link("Terms", destination: AccountStore.origin.appendingPathComponent("terms-and-conditions"))
                Link("Support", destination: AccountStore.origin.appendingPathComponent("support"))
            }
            .font(.footnote)
            .tint(Self.secondary)
            .foregroundStyle(Self.secondary)
            .padding(.bottom, 8)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0xF9 / 255, green: 0xF3 / 255, blue: 0xEE / 255))
        .preferredColorScheme(.light)
        .animation(.easeInOut(duration: 0.3), value: account.state)
    }

    private var title: String {
        switch account.state {
        case .waiting: "You're on the list"
        case .checking: "Otoni"
        default: "Welcome to Otoni"
        }
    }

    private var subtitle: String {
        switch account.state {
        case .waiting(let email): "We'll email \(email) when it's your turn."
        case .failed(let message): message
        case .checking: "Checking your account…"
        default: ""
        }
    }

    @ViewBuilder private var actions: some View {
        switch account.state {
        case .checking:
            ProgressView()
        case .failed where (try? AccountStore.hasStoredSession()) ?? true:
            // Signed in, but otoni.app (or the Keychain) couldn't be reached: retry, don't ask to sign in again.
            VStack(spacing: 10) {
                Button { Task { await account.refresh() } } label: {
                    Text("Try again").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 48)
                        .background(Self.sageDeep, in: Capsule()).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                Button("Sign out") { Task { await account.signOut() } }
                    .buttonStyle(.plain).foregroundStyle(Self.secondary)
            }
            .disabled(account.busy)
        case .waiting:
            VStack(spacing: 10) {
                Button { Task { await account.refresh() } } label: {
                    Text("Check again").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 48)
                        .background(Self.sageDeep, in: Capsule()).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                InviteCodeView()
                Button("Sign out") { Task { await account.signOut() } }
                    .buttonStyle(.plain).foregroundStyle(Self.secondary)
            }
            .disabled(account.busy)
        default:
            VStack(spacing: 10) {
                Button { Task { await account.signIn("apple", using: webAuth) } } label: {
                    Label("Continue with Apple", systemImage: "apple.logo").fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.black, in: Capsule()).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                Button { Task { await account.signIn("google", using: webAuth) } } label: {
                    Label { Text("Continue with Google").fontWeight(.semibold) } icon: { GoogleLogo().frame(width: 17, height: 17) }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.black.opacity(0.08)))
                        .foregroundStyle(Self.ink)
                }
                .buttonStyle(.plain)
                if account.busy { ProgressView().padding(.top, 4) }
            }
            .disabled(account.busy)
        }
    }

    /// The brand pebbles (bundled as brand-pebbles.png), feathered into the cream background.
    @ViewBuilder static var pebbles: some View {
        if let url = Bundle.main.url(forResource: "brand-pebbles", withExtension: "png"), let data = try? Data(contentsOf: url) {
            #if os(macOS)
            if let img = NSImage(data: data) { feathered(Image(nsImage: img).resizable().scaledToFit()) }
            #else
            if let img = UIImage(data: data) { feathered(Image(uiImage: img).resizable().scaledToFit()) }
            #endif
        }
    }

    private static func feathered(_ image: some View) -> some View {
        image.mask(EllipticalGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.6),
                                              .init(color: .clear, location: 0.98)],
                                      center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
    }
}


/// Google's official "G" (cropped from Google's sign-in branding kit, bundled as google-g.png).
/// Falls back to a drawn G if the asset is missing.
struct GoogleLogo: View {
    var body: some View {
        if let url = Bundle.main.url(forResource: "google-g", withExtension: "png"), let data = try? Data(contentsOf: url) {
            #if os(macOS)
            if let img = NSImage(data: data) { Image(nsImage: img).resizable().interpolation(.high).scaledToFit() }
            #else
            if let img = UIImage(data: data) { Image(uiImage: img).resizable().interpolation(.high).scaledToFit() }
            #endif
        } else {
            DrawnGoogleLogo()
        }
    }
}

private struct DrawnGoogleLogo: View {
    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            let line = side * 0.2
            let blue = Color(red: 0x42 / 255, green: 0x85 / 255, blue: 0xF4 / 255)
            let green = Color(red: 0x34 / 255, green: 0xA8 / 255, blue: 0x53 / 255)
            let yellow = Color(red: 0xFB / 255, green: 0xBC / 255, blue: 0x05 / 255)
            let red = Color(red: 0xEA / 255, green: 0x43 / 255, blue: 0x35 / 255)
            ZStack {
                // Arcs run clockwise from 3 o'clock; the gap is at the upper right.
                arc(0.945, 1.0, blue, line)
                arc(0.0, 0.125, blue, line)
                arc(0.125, 0.44, green, line)
                arc(0.44, 0.56, yellow, line)
                arc(0.56, 0.89, red, line)
                // Crossbar.
                Rectangle()
                    .fill(blue)
                    .frame(width: side * 0.5, height: line)
                    .offset(x: side * 0.25 - line * 0.25)
            }
            .frame(width: side, height: side)
            .padding(line / 2)
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    private func arc(_ from: CGFloat, _ to: CGFloat, _ color: Color, _ line: CGFloat) -> some View {
        Circle().trim(from: from, to: to).stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .butt))
    }
}
