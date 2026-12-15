import SwiftUI
import OtoniCore

@main
struct OtoniApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(model)
                .preferredColorScheme(.light)
                .tint(Palette.sageDeep)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    guard phase == .active else { return }
                    // Re-check the account (signed in, off the waitlist) on launch and every return to the app;
                    // only then reconnect (iOS drops sockets in the background).
                    Task {
                        if !AccountPreview.isActive { await AccountStore.shared.refresh() }
                        if AccountPreview.isApproved(AccountStore.shared) { model.autoConnect() }
                    }
                }
                .alert("Couldn't pair", isPresented: Binding(get: { model.pairingError != nil }, set: { if !$0 { model.pairingError = nil } })) {
                    Button("OK") { model.pairingError = nil }
                } message: {
                    Text(model.pairingError ?? "")
                }
                .alert("Pair with “\(model.pendingInvite?.hostName ?? "this Mac")”?",
                       isPresented: Binding(get: { model.pendingInvite != nil }, set: { if !$0 { model.pendingInvite = nil } })) {
                    Button("Pair") { model.confirmPendingInvite() }
                    Button("Cancel", role: .cancel) { model.pendingInvite = nil }
                } message: {
                    Text("Only pair if you just scanned the code shown by Otoni on your own Mac.")
                }
        }
    }
}
