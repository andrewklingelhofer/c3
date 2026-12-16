import AppKit
import SwiftUI
import OtoniCore

// MARK: - Main window (sidebar + grouped settings, like System Settings / Raycast)

enum Pane: String, CaseIterable, Identifiable {
    case home, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Home"
        case .settings: "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .home: "house"
        case .settings: "gearshape"
        }
    }
}

struct MainView: View {
    @EnvironmentObject var host: HostController
    @AppStorage("mainPane") private var paneRaw = Pane.home.rawValue

    private var pane: Binding<Pane?> {
        Binding(get: { Pane(rawValue: paneRaw) ?? .home }, set: { paneRaw = ($0 ?? .home).rawValue })
    }

    var body: some View {
        NavigationSplitView {
            List(selection: pane) {
                ForEach(Pane.allCases) { p in SidebarLabel(pane: p).tag(p) }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            .safeAreaInset(edge: .bottom) { SidebarFooter().environmentObject(host) }
        } detail: {
            Group {
                switch Pane(rawValue: paneRaw) ?? .home {
                case .home: HomePane()
                case .settings: SettingsPane()
                }
            }
            .environmentObject(host)
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.cream)
            .navigationTitle((Pane(rawValue: paneRaw) ?? .home).title)
            .animation(Theme.fade, value: paneRaw)
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 500, idealHeight: 560)
        .preferredColorScheme(.light)
        .tint(Theme.sageDeep)
    }
}

private struct SidebarLabel: View {
    var pane: Pane
    var body: some View {
        Label { Text(pane.title) } icon: { Image(systemName: pane.symbol).foregroundStyle(Theme.sageDeep) }
    }
}

/// Connection status at the bottom of the sidebar.
private struct SidebarFooter: View {
    @EnvironmentObject var host: HostController

    var body: some View {
        HStack(spacing: 8) {
            StatusDot(color: host.connectedDevice != nil ? Theme.sage : Theme.secondaryText.opacity(0.5),
                      text: host.connectedDevice.map { "\($0) connected" } ?? "Waiting for iPhone")
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - Home: status, pairing, devices

private struct HomePane: View {
    @EnvironmentObject var host: HostController

    var body: some View {
        Form {
            Section {
                HStack(spacing: 18) {
                    ArtImage(name: Art.hero, symbol: "iphone", tint: Theme.sage)
                        .frame(width: 84, height: 84)
                        .mask(EllipticalGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.6),
                                                         .init(color: .clear, location: 0.98)],
                                                 center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(headline).font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(Theme.ink)
                        Text(subline).font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    if host.connectedDevice != nil {
                        Button("Disconnect") { host.disconnectAll() }
                    }
                }
                .padding(.vertical, 6)
            }

            if !host.permissions.screenRecording || !host.permissions.accessibility {
                Section("Needs your OK") {
                    PermissionRow(title: "Screen Recording", detail: "Show this Mac on your iPhone", granted: host.permissions.screenRecording,
                                  action: host.requestScreenRecording)
                    PermissionRow(title: "Accessibility", detail: "Allow clicks and typing from your paired device", granted: host.permissions.accessibility,
                                  action: host.requestAccessibility)
                }
            }

            Section("Direct connection") {
                LabeledContent("Listener", value: host.listenerStatus)
                if host.addresses.isEmpty {
                    Text("Connect to Wi-Fi, Ethernet or Tailscale to create a code.")
                }
                ForEach(host.addresses, id: \.self) { address in
                    LabeledContent(DirectRoute(address)?.rawValue ?? "Network", value: address)
                }
            }
            Section("Pair an iPhone") {
                HStack(alignment: .center, spacing: 20) {
                    if let invite = host.invite {
                        PhoneArt(qr: QRCode.image(for: invite.url.absoluteString, size: 360)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                                 paired: false)
                            .scaleEffect(0.8)
                            .frame(width: 196, height: 196)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(host.invite == nil ? "Pair a device" : "Scan with C3 on your iPhone").font(.system(size: 14, weight: .semibold))
                        Text("For access away from home, connect Tailscale on both devices before scanning.")
                            .font(.callout).foregroundStyle(Theme.secondaryText)
                        HStack {
                            Button(host.invite == nil ? "Show Code" : "New Code") { host.createInvite() }
                            if host.invite != nil { Button("Hide Code") { host.cancelInvite() } }
                        }
                        .padding(.top, 2)
                    }
                    Spacer()
                }
            }

            if !host.pairedDevices.isEmpty {
                Section("Devices") {
                    ForEach(host.pairedDevices) { d in
                        DeviceRow(name: d.name, connected: host.connectedDeviceId == d.id) { host.unpair(d.id) }
                    }
                }
            }
        }
        .onAppear { if host.pairedDevices.isEmpty && host.invite == nil { host.createInvite() } }
        .onDisappear { host.cancelInvite() }
    }

    private var headline: String {
        if let d = host.connectedDevice { return "\(d) is connected" }
        return "Waiting for your iPhone"
    }

    private var subline: String {
        if host.connectedDevice != nil { return "This device can see and control your Mac." }
        return "Open C3 on your iPhone."
    }

}

private struct PermissionRow: View {
    var title: String
    var detail: String
    var granted: Bool
    var action: () -> Void

    var body: some View {
        LabeledContent {
            if granted {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.sage)
            } else {
                Button("Allow…", action: action)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

private struct DeviceRow: View {
    var name: String
    var connected: Bool
    var remove: () -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                if connected { Text("Connected").font(.system(size: 12)).foregroundStyle(Theme.sageDeep) }
                Button("Remove", role: .destructive, action: remove)
            }
        } label: {
            Label { Text(name) } icon: { Image(systemName: "iphone").foregroundStyle(Theme.sageDeep) }
        }
    }
}

// MARK: - Settings: one page

private struct SettingsPane: View {
    @EnvironmentObject var host: HostController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section("General") {
                Toggle("Keep this Mac awake", isOn: $host.keepAwake)
                LabeledContent("Setup") {
                    Button("Run Setup Again") {
                        UserDefaults.standard.set(false, forKey: "onboardingComplete")
                        openWindow(id: "onboarding")
                        NSApp.activate()
                    }
                }
            }
            Section("About C3") {
                Text("Direct edition based on C3 by Marcus Gibson")
                Link("Based on Otoni by Ayush Goyal and the Otoni contributors", destination: URL(string: "https://github.com/ayush-goyal/otoni")!)
                Link("MIT License", destination: URL(string: "https://github.com/andrewklingelhofer/c3/blob/main/LICENSE")!)
            }
            Section("Remote access") {
                Text("Use the same local network, or connect both devices to Tailscale. If the Mac’s address changes, scan a new code.")
                Text("After a restart, open C3 manually. Closing this window leaves C3 in the menu bar. Quit C3 to stop sharing.")
            }
        }
    }
}

// MARK: - Menu bar (standard macOS menu)

struct MenuBarMenu: View {
    @EnvironmentObject var host: HostController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(statusLine)
        Divider()
        Button("Open C3") { open(.home) }
        Button("Pair iPhone…") { host.createInvite(); open(.home) }
        if host.connectedDevice != nil {
            Button("Disconnect iPhone") { host.disconnectAll() }
        }
        Divider()
        Button("Settings…") { open(.settings) }
            .keyboardShortcut(",")
        Button("Quit C3") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        if let d = host.connectedDevice { return "\(d) connected" }
        return "Waiting for iPhone"
    }

    private func open(_ pane: Pane) {
        UserDefaults.standard.set(pane.rawValue, forKey: "mainPane")
        openWindow(id: "main")
        NSApp.activate()
    }
}
