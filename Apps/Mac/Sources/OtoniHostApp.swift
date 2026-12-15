import SwiftUI
import OtoniCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Closing the window keeps Otoni running in the menu bar so your phone can still connect.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillFinishLaunching(_ notification: Notification) {
        Art.prewarm()
    }
}

/// Decides which window opens at launch.
enum LaunchPlan {
    private static let env = ProcessInfo.processInfo.environment
    private static let completed = UserDefaults.standard.bool(forKey: "onboardingComplete")
    private static let permitted = Permissions.screenRecording && Permissions.accessibility
    /// Same cache AccountStore uses: an approved account within the 14-day offline grace.
    private static let approved: Bool = {
        guard AccountStore.isRequired else { return true }
        guard let at = UserDefaults.standard.object(forKey: "accountApprovedAt") as? Date, at <= Date() else { return false }
        return Date().timeIntervalSince(at) < 14 * 86_400
    }()

    /// Debug: OTONI_ONBOARDING_STEP=<0-2> starts onboarding at that step (implies OTONI_SHOW_ONBOARDING).
    /// Otherwise someone who finished setup but lost a permission lands straight on Allow access.
    static let onboardingStep = Int(env["OTONI_ONBOARDING_STEP"] ?? "") ?? OnboardingStep.access.rawValue // the sign-in screen already welcomes you

    /// Onboarding shows on first launch, whenever required permissions are missing,
    /// or always with OTONI_SHOW_ONBOARDING=1.
    static let showOnboarding: Bool =
        env["OTONI_SHOW_ONBOARDING"] != nil || env["OTONI_ONBOARDING_STEP"] != nil || !completed || !permitted || !approved

    /// Debug: OTONI_SHOW_MAIN=1 also opens the main window.
    static let showMain: Bool = !showOnboarding || env["OTONI_SHOW_MAIN"] != nil
}

@main
struct OtoniHostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var host = HostController()

    var body: some Scene {
        Window("Otoni Setup", id: "onboarding") {
            Gated {
                OnboardingView(initialStep: LaunchPlan.onboardingStep)
                    .environmentObject(host)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultWindowPlacement { _, _ in WindowPlacement(.center) }
        .defaultLaunchBehavior(LaunchPlan.showOnboarding ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        Window("Otoni", id: "main") {
            Gated {
                MainView()
                    .environmentObject(host)
            }
        }
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 780, height: 540)
        .defaultWindowPlacement { _, _ in WindowPlacement(.center) }
        .defaultLaunchBehavior(LaunchPlan.showMain ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        Window("Otoni Account", id: "account") {
            OtoniAccountView().frame(width: 380, height: 380)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // Standard macOS menu, with the pebbles logo as a template icon.
        MenuBarExtra {
            MenuBarMenu().environmentObject(host)
        } label: {
            Image(nsImage: host.connectedDevice == nil ? MenuBarIcon.idle : MenuBarIcon.connected)
        }
        .menuBarExtraStyle(.menu)
    }
}
