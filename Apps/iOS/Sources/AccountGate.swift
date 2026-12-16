import AuthenticationServices
import SwiftUI

/// What the iPhone UI should treat as the account state: the real `AccountStore` state, or (DEBUG only)
/// `-C3Account checking|signedOut|waiting|approved|failed` for screenshots. AccountStore itself is untouched.
enum AccountPreview {
    static let override: AccountStore.State? = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-C3Account"), i + 1 < args.count {
            switch args[i + 1] {
            case "checking": return .checking
            case "signedOut": return .signedOut
            case "waiting": return .waiting(email: "you@example.com")
            case "failed": return .failed("Couldn't reach the account server. Check your connection.")
            default: return .approved(email: "you@example.com")
            }
        }
        // Other UI previews assume a signed-in, approved account.
        if PreviewState.current != .off || PreviewState.onboardingStep != nil { return .approved(email: "you@example.com") }
        #endif
        return nil
    }()

    static var isActive: Bool { override != nil }

    @MainActor static func state(_ store: AccountStore) -> AccountStore.State { override ?? store.state }

    @MainActor static func isApproved(_ store: AccountStore) -> Bool {
        if case .approved = state(store) { return true }
        return false
    }
}

/// The sign-in / waitlist gate on iPhone. Same flow and calls as the shared `AccountGateView`
/// (sign in with Apple or Google, check again, sign out), drawn in the app's own calm style and
/// fed from `AccountPreview.state` so every state can be previewed.
struct AccountGate: View {
    @ObservedObject var account = AccountStore.shared
    @Environment(\.webAuthenticationSession) private var webAuth

    private var state: AccountStore.State { AccountPreview.state(account) }

    var body: some View {
        ScrollView(.vertical) {
            content.containerRelativeFrame(.horizontal)
                .frame(minHeight: availableHeight)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
    }

    @State private var availableHeight: CGFloat = 0

    private var content: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            AccountGateView.brandMark
                .frame(width: 240, height: 200)
            VStack(spacing: 10) {
                Text(title)
                    .font(.rounded(.largeTitle))
                    .foregroundStyle(Palette.ink)
                    .contentTransition(.opacity)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(Palette.secondary)
                        .contentTransition(.opacity)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.top, 24)
            .padding(.horizontal, 8)
            Spacer(minLength: 0)

            actions
                .transition(.opacity)
                .disabled(account.busy)

            HStack(spacing: 20) {
                if let origin = AccountStore.origin {
                    Link("Privacy", destination: origin.appendingPathComponent("privacy-policy"))
                    Link("Terms", destination: origin.appendingPathComponent("terms-and-conditions"))
                    Link("Support", destination: origin.appendingPathComponent("support"))
                }
            }
            .font(.footnote)
            .tint(Palette.secondary)
            .padding(.top, 18)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 8)
        .animation(.calm, value: state)
        .animation(.calm, value: account.busy)
    }

    private var title: String {
        switch state {
        case .waiting: "You're on the list"
        case .checking: "C3"
        default: "Welcome to C3"
        }
    }

    private var subtitle: String {
        switch state {
        case .waiting(let email): "We'll email \(email) when it's your turn."
        case .failed(let message): message
        case .checking: "Checking your account…"
        default: ""
        }
    }

    @ViewBuilder private var actions: some View {
        switch state {
        case .checking, .approved:
            ProgressView()
                .tint(Palette.sage)
                .frame(height: 122)
        case .waiting:
            VStack(spacing: 6) {
                Button("Check again") {
                    Haptics.tap(.light)
                    Task { await account.refresh() }
                }
                .buttonStyle(PrimaryButtonStyle())
                InviteCodeView()
                Button("Sign out") { Task { await account.signOut() } }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.secondary)
                    .frame(minHeight: 44)
                    .buttonStyle(.plain)
            }
        case .signedOut, .failed:
            VStack(spacing: 10) {
                Button {
                    Haptics.tap(.light)
                    Task { await account.signIn("apple", using: webAuth) }
                } label: {
                    Label("Continue with Apple", systemImage: "apple.logo")
                        .font(.rounded(.headline))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(Capsule().fill(Palette.ink))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .shadow(color: Palette.shadow.opacity(0.25), radius: 12, y: 6)

                Button {
                    Haptics.tap(.light)
                    Task { await account.signIn("google", using: webAuth) }
                } label: {
                    Label { Text("Continue with Google") } icon: { GoogleLogo().frame(width: 18, height: 18) }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .overlay(alignment: .top) {
                if account.busy { ProgressView().tint(Palette.sage).offset(y: -36) }
            }
        }
    }
}
