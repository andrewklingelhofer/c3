import AppKit
import Combine
import Foundation
import IOKit.pwr_mgt
import ScreenCaptureKit
import OtoniCore

@MainActor
final class HostController: ObservableObject {
    nonisolated static let port = OtoniConstants.defaultPort

    @Published private(set) var permissions = Permissions.current
    @Published private(set) var listenerStatus = "Starting…"
    @Published private(set) var pairedDevices: [HostIdentity.PairedDevice] = []
    @Published private(set) var connectedDevice: String?
    @Published private(set) var connectedDeviceId: String?
    @Published private(set) var media: ClientSession.Media = .none
    @Published private(set) var invite: PairingInvite?
    @Published private(set) var addresses: [String] = []
    @Published var keepAwake: Bool = UserDefaults.standard.object(forKey: "keepAwake") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepAwake, forKey: "keepAwake")
            updatePower()
        }
    }

    let identity = HostIdentity()
    private let server = SignalingServer()
    private let injector = InputInjector()
    private var sessions: [UUID: ClientSession] = [:]
    private var active: ClientSession?
    private let idleSleep = PowerAssertion()
    private let displaySleep = PowerAssertion()
    private var timers: [Timer] = []

    init() {
        refreshDevices()
        addresses = NetworkAddresses.pairingAddresses()
        identity.onDevicesChanged = { [weak self] in self?.refreshDevices() }

        server.onState = { [weak self] in self?.listenerStatus = $0 }
        server.onConnection = { [weak self] in self?.accept($0) }
        server.start()
        updatePower()
        timers.append(Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let now = Permissions.current
                if now != self.permissions { self.permissions = now } // don't re-render windows when nothing changed
            }
        })
        // Refresh visible codes when the network changes or they approach expiry.
        timers.append(Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let current = NetworkAddresses.pairingAddresses()
                if self.addresses != current { self.addresses = current }
                if self.showingInvite, (self.invite?.addresses ?? []) != current ||
                    Date().timeIntervalSince(self.inviteCreatedAt) > OtoniConstants.pairingInviteLifetime - 30 {
                    self.createInvite()
                }
            }
        })
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdownForQuit() }
        }
    }

    private var showingInvite = false
    // MARK: Pairing

    private var inviteCreatedAt = Date.distantPast

    /// A fresh pairing code. Older codes stop working, so only the QR on screen can pair.
    func createInvite() {
        showingInvite = true
        addresses = NetworkAddresses.pairingAddresses()
        identity.cancelInvites()
        inviteCreatedAt = Date()
        invite = addresses.isEmpty ? nil : identity.makeInvite(port: Self.port, addresses: addresses)
    }

    /// A pairing attempt uses up the code even when it is denied, times out or the phone gives up.
    /// Show a new code then, so the QR on screen is never a dead one.
    private func replaceUsedInvite() {
        guard showingInvite, let shown = invite, identity.inviteToken(id: shown.inviteId) == nil else { return }
        createInvite()
    }

    func cancelInvite() {
        showingInvite = false
        identity.cancelInvites()
        invite = nil
    }

    /// Runs synchronously while the app quits.
    private func shutdownForQuit() {
        server.stop()
        injector.shutdownNow()
        idleSleep.release()
        displaySleep.release()
    }

    func unpair(_ id: String) {
        identity.remove(id)
        refreshDevices()
        for s in sessions.values where s.deviceId == id { s.disconnect(reason: "This device was removed on the Mac.") }
    }

    func disconnectAll() {
        for s in sessions.values { s.disconnect(reason: "Disconnected from the Mac.") }
    }

    private func refreshDevices() {
        pairedDevices = identity.devices.values.sorted { $0.pairedAt > $1.pairedAt }
    }

    private func accept(_ channel: WebSocketChannel) {
        let s = ClientSession(channel: channel, identity: identity, injector: injector) { [weak self] in
            self?.hostInfo() ?? HostInfo(hostName: "Mac", displays: [], permissions: Permissions.current)
        }
        sessions[s.id] = s
        s.onAuthenticated = { [weak self] s in
            guard let self else { return }
            // One controller at a time. The newest connection wins (e.g. phone reconnecting after a network switch).
            if let old = self.active, old.id != s.id {
                old.disconnect(reason: "Another device connected.")
            }
            self.active = s
            if let id = s.deviceId { self.identity.markSeen(id) }
            self.cancelInvite()
            self.refresh()
        }
        s.onHandshakeFailed = { [weak self] s in
            self?.server.recordFailure(key: s.channel.peerKey)
            self?.replaceUsedInvite()
        }
        s.onChange = { [weak self] _ in self?.refresh() }
        s.onClosed = { [weak self] s in
            guard let self else { return }
            self.sessions[s.id] = nil
            self.replaceUsedInvite()
            if self.active?.id == s.id {
                self.active = nil
            }
            self.refresh()
        }
        s.start()
    }

    private func refresh() {
        connectedDevice = active?.deviceName
        connectedDeviceId = active?.deviceId
        media = active?.media ?? .none
        updatePower()
    }

    private func hostInfo() -> HostInfo {
        let displays = NSScreen.screens.compactMap { screen -> DisplayInfo? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            return DisplayInfo(id: id, name: screen.localizedName, widthPoints: Int(screen.frame.width),
                               heightPoints: Int(screen.frame.height), isMain: id == CGMainDisplayID())
        }
        var info = HostInfo(hostName: identity.hostName, displays: displays, permissions: Permissions.current)
        info.supportsDisplaySelection = true
        return info
    }

    // MARK: Power

    /// Keep the Mac reachable (no idle sleep) and keep the display on while streaming,
    /// otherwise the screen locks and capture shows the lock screen.
    private func updatePower() {
        if keepAwake {
            idleSleep.hold(kIOPMAssertionTypePreventUserIdleSystemSleep as String, reason: "C3: reachable from your phone")
        } else {
            idleSleep.release()
        }
        if media != .none {
            displaySleep.hold(kIOPMAssertionTypePreventUserIdleDisplaySleep as String, reason: "C3: streaming to your phone")
        } else {
            displaySleep.release()
        }
    }

    func requestScreenRecording() { Permissions.requestScreenRecording() }

    /// macOS 15+ shows a second prompt ("…bypass the system private window picker…") the first time an app
    /// captures the screen directly, separate from the Screen Recording permission. Call this right after
    /// Screen Recording is granted (in onboarding) so that prompt appears there, not later when the phone
    /// connects. Does one tiny off-screen capture and throws the result away.
    @Published private(set) var screenCaptureConfirmed = UserDefaults.standard.bool(forKey: "screenCaptureConfirmed")

    func confirmScreenCapture() {
        guard Permissions.screenRecording else { return }
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first else { return }
                let cfg = SCStreamConfiguration()
                cfg.width = 64
                cfg.height = 40
                _ = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg)
                screenCaptureConfirmed = true
                UserDefaults.standard.set(true, forKey: "screenCaptureConfirmed")
            } catch {
                NSLog("C3: test capture failed: \(error)")
            }
        }
    }
    func requestAccessibility() { Permissions.requestAccessibility() }
}
