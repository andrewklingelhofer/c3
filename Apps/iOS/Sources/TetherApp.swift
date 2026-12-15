import SwiftUI
import TetherCore

@main
struct TetherApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(model)
                .preferredColorScheme(.light)
                .tint(Palette.sageDeep)
                .onOpenURL { model.handle(url: $0) }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    // iOS drops sockets in the background; reconnect when you come back.
                    if phase == .active { model.autoConnect() }
                }
                .alert("Couldn't pair", isPresented: Binding(get: { model.pairingError != nil }, set: { if !$0 { model.pairingError = nil } })) {
                    Button("OK") { model.pairingError = nil }
                } message: {
                    Text(model.pairingError ?? "")
                }
        }
    }
}
