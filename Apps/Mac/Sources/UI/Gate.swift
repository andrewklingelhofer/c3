import SwiftUI

/// Shows the otoni.app sign-in / waitlist screen until the account is approved, then `content`.
struct Gated<Content: View>: View {
    @ObservedObject private var account = AccountStore.shared
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            if account.isApproved {
                content().transition(.opacity)
            } else {
                AccountGateView()
                    // Fills whatever window it's in (no white bands), never smaller than the sign-in layout needs.
                    .frame(minWidth: 520, idealWidth: 620, maxWidth: .infinity, minHeight: 520, idealHeight: 640, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: account.isApproved)
    }
}
