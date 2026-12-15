import AppKit
import SwiftUI
import TetherCore

// MARK: - Main window (sidebar + grouped settings, like System Settings / Raycast)

enum Pane: String, CaseIterable, Identifiable {
    case overview, iphone, skydive, voice, network, general, account, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .iphone: "iPhone"
        case .skydive: "Skydive"
        case .voice: "Voice"
        case .network: "Network"
        case .general: "General"
        case .account: "Account"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "house"
        case .iphone: "iphone"
        case .skydive: "sparkles"
        case .voice: "waveform"
        case .network: "network"
        case .general: "gearshape"
        case .account: "person.crop.circle"
        case .about: "info.circle"
        }
    }
}

struct MainView: View {
    @EnvironmentObject var host: HostController
    @AppStorage("mainPane") private var paneRaw = Pane.overview.rawValue

    private var pane: Binding<Pane?> {
        Binding(get: { Pane(rawValue: paneRaw) ?? .overview }, set: { paneRaw = ($0 ?? .overview).rawValue })
    }

    var body: some View {
        NavigationSplitView {
            List(selection: pane) {
                Section {
                    ForEach([Pane.overview, .iphone, .skydive, .voice, .network]) { p in
                        SidebarLabel(pane: p).tag(p)
                    }
                }
                Section {
                    ForEach([Pane.general, .account, .about]) { p in
                        SidebarLabel(pane: p).tag(p)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            .safeAreaInset(edge: .bottom) { SidebarFooter().environmentObject(host) }
        } detail: {
            Group {
                switch Pane(rawValue: paneRaw) ?? .overview {
                case .overview: OverviewPane()
                case .iphone: IPhonePane()
                case .skydive: SkydivePane()
                case .voice: VoicePane()
                case .network: NetworkPane(relay: host.relay)
                case .general: GeneralPane()
                case .account: AccountPane()
                case .about: AboutPane()
                }
            }
            .environmentObject(host)
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.cream)
            .navigationTitle((Pane(rawValue: paneRaw) ?? .overview).title)
            .animation(Theme.fade, value: paneRaw)
        }
        .frame(minWidth: 700, idealWidth: 780, minHeight: 480, idealHeight: 540)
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

// MARK: - Overview

private struct OverviewPane: View {
    @EnvironmentObject var host: HostController
    @AppStorage("mainPane") private var paneRaw = Pane.overview.rawValue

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
                    } else {
                        Button("Pair iPhone") { paneRaw = Pane.iphone.rawValue }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.vertical, 6)
            }

            if !host.permissions.screenRecording || !host.permissions.accessibility {
                Section("Needs your OK") {
                    PermissionRow(title: "Screen Recording", detail: "Show this Mac on your iPhone", granted: host.permissions.screenRecording,
                                  action: host.requestScreenRecording)
                    PermissionRow(title: "Accessibility", detail: "Let Otoni press Skydive's buttons", granted: host.permissions.accessibility,
                                  action: host.requestAccessibility)
                }
            }

            Section("Right now") {
                LabeledContent("iPhone") { Text(host.connectedDevice ?? "Not connected").foregroundStyle(Theme.secondaryText) }
                LabeledContent("Screen") { Text(screenText).foregroundStyle(Theme.secondaryText) }
                LabeledContent("Voice") { Text(host.voiceStatus.active ? "Live into Skydive" : "Idle").foregroundStyle(Theme.secondaryText) }
                LabeledContent("Skydive") { Text(skydiveText).foregroundStyle(Theme.secondaryText) }
            }
        }
    }

    private var headline: String {
        if let d = host.connectedDevice { return "\(d) is connected" }
        return "Waiting for your iPhone"
    }

    private var subline: String {
        if host.connectedDevice != nil { return host.voiceStatus.active ? "Your voice is going to Skydive." : "Ready when you are." }
        return "Open Otoni on your iPhone."
    }

    private var screenText: String {
        switch host.media {
        case .live: "Live"
        case .glance: "Glance"
        case .none: "Off"
        }
    }

    private var skydiveText: String {
        let s = host.skydiveState
        if !s.installed { return "Not installed" }
        if !s.running { return "Not running" }
        return s.status ?? "Ready"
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

// MARK: - iPhone

private struct IPhonePane: View {
    @EnvironmentObject var host: HostController

    var body: some View {
        Form {
            Section("Pair a new iPhone") {
                HStack(alignment: .center, spacing: 20) {
                    PhoneArt(qr: host.invite.flatMap { QRCode.image(for: $0.url.absoluteString, size: 360)?.cgImage(forProposedRect: nil, context: nil, hints: nil) },
                             paired: false)
                        .scaleEffect(0.72)
                        .frame(width: 180, height: 180)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Scan with your iPhone's Camera").font(.system(size: 14, weight: .semibold))
                        Text("Works once, for 10 minutes.").font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                        HStack {
                            Button("New Code") { host.createInvite() }
                            if let url = host.invite?.url {
                                Button("Copy Link") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            Section("Devices") {
                if host.pairedDevices.isEmpty && host.cloudDevices.isEmpty {
                    Text("No iPhones yet").foregroundStyle(Theme.secondaryText)
                }
                ForEach(host.pairedDevices) { d in
                    DeviceRow(name: d.name, detail: "Paired with a code", connected: host.connectedDevice == d.name) { host.unpair(d.id) }
                }
                ForEach(host.cloudDevices, id: \.deviceId) { d in
                    DeviceRow(name: d.name, detail: "Same iCloud account", connected: host.connectedDevice == d.name) { host.unpair(d.deviceId) }
                }
            }

            Section("iCloud") {
                LabeledContent("Automatic pairing") {
                    Text(CloudDirectory.isEnabled && CloudDirectory.isSignedIn ? "On" : "Off").foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .onAppear { if host.invite == nil { host.createInvite() } }
    }
}

private struct DeviceRow: View {
    var name: String
    var detail: String
    var connected: Bool
    var remove: () -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                if connected { Text("Connected").font(.system(size: 12)).foregroundStyle(Theme.sageDeep) }
                Button("Remove", role: .destructive, action: remove)
            }
        } label: {
            Label {
                Text(name)
                Text(detail)
            } icon: {
                Image(systemName: "iphone").foregroundStyle(Theme.sageDeep)
            }
        }
    }
}

// MARK: - Skydive

private struct SkydivePane: View {
    @EnvironmentObject var host: HostController

    var body: some View {
        Form {
            Section {
                LabeledContent("Status") { Text(status).foregroundStyle(Theme.secondaryText) }
                if let last = host.skydiveState.lines.last {
                    LabeledContent("Last reply") { Text(last).foregroundStyle(Theme.secondaryText).lineLimit(3).multilineTextAlignment(.trailing) }
                }
            }
            Section {
                LabeledContent {
                    ShortcutRecorder(shortcut: $host.skydiveShortcut)
                } label: {
                    Text("Skydive shortcut")
                    Text("Otoni uses it to open Skydive's launcher")
                }
            }
            Section {
                HStack {
                    Button("Open Skydive") { host.skydive.perform(.open) }
                    Button("Stop Skydive") { host.skydive.perform(.stop) }
                    Spacer()
                }
            }
        }
    }

    private var status: String {
        let s = host.skydiveState
        if !s.installed { return "Not installed — open the ChatGPT app to set up Skydive" }
        if !s.running { return "Not running" }
        return s.status ?? "Ready"
    }
}

// MARK: - Voice

private struct VoicePane: View {
    @EnvironmentObject var host: HostController
    @AppStorage("voicePauseAfter") private var pauseAfter: Double = 180
    @AppStorage("endSkydiveOnDisconnect") private var endOnDisconnect = true

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    if host.voiceStatus.active {
                        Text("Live").foregroundStyle(Theme.sageDeep)
                    } else if host.voiceReady {
                        Text("Ready").foregroundStyle(Theme.secondaryText)
                    } else {
                        Button("Set Up") { host.setUpVoice() }
                    }
                } label: {
                    Text("Otoni Microphone")
                    Text("Your iPhone's voice goes into Skydive through this")
                }
            }
            Section("Save usage") {
                Picker(selection: $pauseAfter) {
                    Text("1 minute").tag(60.0)
                    Text("3 minutes").tag(180.0)
                    Text("5 minutes").tag(300.0)
                    Text("10 minutes").tag(600.0)
                    Text("Never").tag(0.0)
                } label: {
                    Text("Pause when nobody's talking")
                    Text("Skydive voice time counts toward your ChatGPT usage")
                }
                Toggle(isOn: $endOnDisconnect) {
                    Text("End Skydive's voice when iPhone leaves")
                    Text("Only sessions Otoni started")
                }
            }
        }
    }
}

// MARK: - Network

private struct NetworkPane: View {
    @EnvironmentObject var host: HostController
    @ObservedObject var relay: RelayClient

    private var lan: String? { host.addresses.first { !$0.hasSuffix(".ts.net") && !NetworkAddresses.isCGNAT($0) && !$0.hasSuffix(".local") } }
    private var tailscale: String? { host.addresses.first { $0.hasSuffix(".ts.net") } ?? host.addresses.first { NetworkAddresses.isCGNAT($0) } }

    var body: some View {
        Form {
            Section("Reachable from") {
                LabeledContent("Same Wi‑Fi") { Text(lan ?? "Not on a network").foregroundStyle(Theme.secondaryText).textSelection(.enabled) }
                LabeledContent("Tailscale") { Text(tailscale ?? "Not running").foregroundStyle(Theme.secondaryText).textSelection(.enabled) }
                LabeledContent("Anywhere (relay)") { Text(relayStatus).foregroundStyle(Theme.secondaryText) }
            }
            Section {
                TextField(text: $relay.baseURL, prompt: Text("https://…workers.dev")) {
                    Text("Relay URL")
                    Text("Your free Cloudflare relay")
                }
                LabeledContent("Relay ID") { Text(relay.hostId).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondaryText).textSelection(.enabled) }
            }
        }
    }

    private var relayStatus: String {
        switch relay.status {
        case .online: "Online"
        case .connecting: "Connecting…"
        case .failed(let m): m
        case .off: relay.isConfigured ? "Off" : "Not set up"
        }
    }
}

// MARK: - General

private struct GeneralPane: View {
    @EnvironmentObject var host: HostController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                Toggle("Open Otoni at login", isOn: $host.launchAtLogin)
                Toggle(isOn: $host.keepAwake) {
                    Text("Keep this Mac awake")
                    Text("So your iPhone can always reach it")
                }
            }
            Section {
                LabeledContent("Setup") {
                    Button("Run Setup Again") {
                        UserDefaults.standard.set(false, forKey: "onboardingComplete")
                        openWindow(id: "onboarding")
                        NSApp.activate()
                    }
                }
            }
        }
    }
}

// MARK: - Account / About

private struct AccountPane: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("Open Account…") { openWindow(id: "account"); NSApp.activate() }
                } label: {
                    Text("Otoni account")
                    Text("Waitlist and invites")
                }
            }
        }
    }
}

private struct AboutPane: View {
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            AppIconView(size: 96)
            Text("Otoni").font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(Theme.ink)
            Text("Talk to your Mac from anywhere.").foregroundStyle(Theme.secondaryText)
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")")
                .font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Menu bar (standard macOS menu)

struct MenuBarMenu: View {
    @EnvironmentObject var host: HostController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(statusLine)
        if host.skydiveState.running {
            Text("Skydive: \(host.skydiveState.status ?? "Ready")")
        }
        Divider()
        Button("Open Otoni") { open(.overview) }
        Button("Pair iPhone…") { open(.iphone) }
        if host.connectedDevice != nil {
            Button("Disconnect iPhone") { host.disconnectAll() }
        }
        Divider()
        Button("Settings…") { open(.general) }
            .keyboardShortcut(",")
        Button("Quit Otoni") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        if let d = host.connectedDevice { return host.voiceStatus.active ? "\(d) · voice live" : "\(d) connected" }
        return "Waiting for iPhone"
    }

    private func open(_ pane: Pane) {
        UserDefaults.standard.set(pane.rawValue, forKey: "mainPane")
        openWindow(id: "main")
        NSApp.activate()
    }
}
