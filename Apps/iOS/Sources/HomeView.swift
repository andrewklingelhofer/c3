import SwiftUI
import OtoniCore

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var previewConnection: HostConnection?

    var body: some View {
        ZStack {
            Backdrop()
            Group {
                if PreviewState.current == .empty {
                    EmptyHome()
                } else if let c = previewConnection ?? model.connection {
                    SessionHome(connection: c)
                        .id(ObjectIdentifier(c))
                } else {
                    EmptyHome()
                }
            }
            .transition(.opacity)
        }
        .animation(.calm, value: model.connection?.host.id)
        .onOpenURL { model.handle(url: $0, confirm: true) }
        .task {
            #if DEBUG
            if PreviewState.current.fakesSession, let h = PreviewState.fakeHost() {
                previewConnection = HostConnection(host: h, identity: model.identity)
            }
            #endif
        }
    }
}

// MARK: - Connected

struct SessionHome: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var connection: HostConnection
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private enum Mode { case trackpad, keys }
    @State private var mode = Mode.trackpad
    @State private var pointer = RemotePointer()
    @AppStorage("pointerSpeed") private var pointerSpeed = 1.0
    @State private var precision = false
    @AppStorage("leftHanded") private var leftHanded = false
    @State private var fullscreen = false
    /// Full screen was entered by rotating to landscape, so rotating back exits it.
    @State private var byRotation = false
    @State private var pasteLink = false
    @State private var scanning = false
    @State private var link = ""

    private var isPreview: Bool { connection.host.id == "preview" }
    private var canGoFullscreen: Bool { connection.phase == .streaming || isPreview }

    /// A window this large is an open iPhone Duo or an iPad: give the Mac screen the top half and the
    /// controls the bottom half. Decided from the window's size, so it follows folding and resizing.
    private static let splitMinimum: CGFloat = 600

    var body: some View {
        GeometryReader { geo in
            if geo.size.width >= Self.splitMinimum && geo.size.height >= Self.splitMinimum {
                // Split at the middle of the whole window (the Duo's hinge), not of the safe area.
                let insets = geo.safeAreaInsets
                let topHeight = max(0, (geo.size.height + insets.top + insets.bottom) / 2 - insets.top)
                VStack(spacing: 0) {
                    screenArea
                        .frame(height: topHeight)
                    dock(split: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            } else {
                screenArea
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        dock(split: false)
                            .frame(maxWidth: .infinity)
                    }
            }
        }
        .fullScreenCover(isPresented: $fullscreen, onDismiss: { byRotation = false }) {
            FullscreenView(connection: connection, exitOnPortrait: byRotation)
                .environmentObject(model)
        }
        .pairingLinkAlert(isPresented: $pasteLink, link: $link)
        .pairingScanner(isPresented: $scanning, model: model)
        .onAppear {
            if verticalSizeClass == .compact { enterByRotation() }
            if PreviewState.current == .fullscreen { fullscreen = true }
        }
        .onChange(of: connection.phase) { _, phase in
            if phase == .streaming && verticalSizeClass == .compact { enterByRotation() }
            if phase != .streaming {
                releaseDrag()
                mode = .trackpad
                pointer = RemotePointer()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { releaseDrag() }
        }
        .onChange(of: verticalSizeClass) { _, c in
            // iPhone landscape = compact height: go full screen like a video player.
            if c == .compact { enterByRotation() } else if fullscreen, byRotation { fullscreen = false }
        }
    }

    private func enterByRotation() {
        guard canGoFullscreen, !fullscreen else { return }
        byRotation = true
        fullscreen = true
    }

    // MARK: Remote controls

    private var screenArea: some View {
        VStack(spacing: 0) {
            StatusPill(connection: connection, pasteLink: $pasteLink, scanning: $scanning, preview: isPreview)
                .padding(.horizontal, 20)
                .padding(.top, 6)
            screenCard
                .frame(maxHeight: .infinity, alignment: .center)
        }
    }

    private func dock(split: Bool) -> some View {
        VStack(spacing: 10) {
            if canGoFullscreen {
                Picker("Control mode", selection: $mode) {
                    Text("Trackpad").tag(Mode.trackpad)
                    Text("Keys").tag(Mode.keys)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)
            }
            if !canGoFullscreen {
                Text(connection.host.pendingInviteId == nil
                     ? "Keep C3 open on your Mac and connect to the same network or Tailscale."
                     : "Approve the pairing request on your Mac. If the code expires, scan a new one.")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            } else if mode == .trackpad {
                trackpad(fill: split)
                    .overlay(alignment: leftHanded ? .topLeading : .topTrailing) {
                        Button {
                            precision.toggle()
                            Haptics.tap(.light)
                        } label: {
                            Image(systemName: "scope")
                                .foregroundStyle(precision ? .white : Palette.ink)
                                .frame(width: 44, height: 44)
                                .background(precision ? Palette.sageDeep : Palette.surface, in: Circle())
                        }
                        .accessibilityLabel("Precision mode")
                        .accessibilityValue(precision ? "On" : "Off")
                        .padding(6)
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
            } else {
                RemoteKeyboard(send: sendInput)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
            }
        }
        .padding(.top, split ? 12 : 0)
        .frame(maxWidth: split ? 760 : 560)
        .onChange(of: mode) { _, _ in
            releaseDrag()
            Haptics.tap(.light)
        }
        .onChange(of: fullscreen) { _, open in if open { releaseDrag() } }
        .onDisappear { releaseDrag() }
    }

    private func trackpad(fill: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(pointer.dragging ? Palette.mint : Palette.surface)
            VStack(spacing: 8) {
                Image(systemName: pointer.dragging ? "hand.draw.fill" : "cursorarrow.motionlines")
                    .font(.title2)
                Text(pointer.dragging ? "Lift to drop" : "Tap to click · Hold to drag")
                    .font(.rounded(.subheadline))
                Text("Two fingers to scroll or right-click")
                    .font(.footnote)
            }
            .foregroundStyle(Palette.ink)
            .allowsHitTesting(false)
            TrackpadSurface(move: { delta, width in
                let scale = precision ? 0.25 : pointerSpeed
                sendInput(pointer.move(dx: Double(delta.x) * scale, dy: Double(delta.y) * scale,
                                       width: Double(width), aspect: Double(aspect)))
            }, scroll: { delta, began in
                if began { sendInput(pointer.position) }
                sendInput(.scroll(dx: Double(delta.x) * 2, dy: Double(delta.y) * 2))
            }, click: { button in
                pointer.click(button).forEach(sendInput)
                Haptics.tap(.light)
            }, drag: { down in
                pointer.setDragging(down).forEach(sendInput)
                Haptics.tap(.medium)
            }, refreshRate: { connection.maximumFramesPerSecond = $0 })
        }
        .frame(minHeight: 148, maxHeight: fill ? .infinity : 148)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mac trackpad")
        .accessibilityAction(named: "Move left") { nudge(-1, 0) }
        .accessibilityAction(named: "Move right") { nudge(1, 0) }
        .accessibilityAction(named: "Move up") { nudge(0, -1) }
        .accessibilityAction(named: "Move down") { nudge(0, 1) }
        .accessibilityAction(named: "Click") { pointer.click(.left).forEach(sendInput) }
        .accessibilityAction(named: "Right click") { pointer.click(.right).forEach(sendInput) }
    }

    private func nudge(_ x: Double, _ y: Double) {
        sendInput(pointer.move(dx: x, dy: y, width: precision ? 100 : 20, aspect: Double(aspect)))
    }

    private func sendInput(_ event: InputEvent) {
        guard !isPreview, connection.phase == .streaming, scenePhase == .active, !fullscreen else { return }
        connection.send(event)
    }

    private func releaseDrag() {
        let events = pointer.setDragging(false)
        // A release must still reach the Mac when the scene becomes inactive.
        if !isPreview { events.forEach { connection.send($0) } }
    }

    // MARK: Screen

    /// The Mac screen's shape: the real stream's aspect when we know it, else 16:10.
    private var aspect: CGFloat {
        if let s = connection.videoSize, s.width > 0, s.height > 0 { return s.width / s.height }
        if let s = connection.glanceImage?.size, s.width > 0, s.height > 0 { return s.width / s.height }
        return 16.0 / 10.0
    }

    private var screenCard: some View {
        let outer = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let inner = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return ZStack {
            Group {
                if isPreview {
                    FakeDesktop()
                } else {
                    RemoteScreenView(image: connection.glanceImage,
                                     sink: connection.media == .live ? connection.videoSink : nil,
                                     sinkSize: connection.videoSize, interactive: false,
                                     pointer: mode == .trackpad ? pointer : nil)
                        .id(connection.attempt)
                }
            }
            .background(Color(hex: 0x1E221D).opacity(connection.phase == .streaming || isPreview ? 1 : 0))
            .overlay {
                if mode == .trackpad && isPreview {
                    GeometryReader { frame in
                        Circle()
                            .fill(Palette.sageDeep.opacity(0.35))
                            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                            .frame(width: 18, height: 18)
                            .shadow(radius: 2)
                            .position(x: CGFloat(pointer.x) * frame.size.width,
                                      y: CGFloat(pointer.y) * frame.size.height)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .clipShape(inner)
            screenOverlay
        }
        .aspectRatio(aspect, contentMode: .fit)
        .padding(7)
        .background(outer.fill(.white.opacity(0.75)))
        .overlay(outer.strokeBorder(.white, lineWidth: 1))
        .shadow(color: Palette.shadow.opacity(0.25), radius: 22, y: 12)
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            if let notice = connection.statusNotice {
                Text(notice)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .creamGlass(in: Capsule())
                    .padding(22)
                    .onTapGesture { connection.dismissNotice() }
                    .transition(.opacity)
            }
        }
        .animation(.calm, value: connection.phase)
        .animation(.calm, value: connection.notice)
        .contentShape(outer)
        .onTapGesture {
            guard canGoFullscreen else { return }
            Haptics.tap(.soft)
            byRotation = false
            fullscreen = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mac screen")
        .accessibilityHint("Opens full screen")
    }

    @ViewBuilder private var screenOverlay: some View {
        if !isPreview {
            switch connection.phase {
            case .streaming:
                EmptyView()
            case .failed, .idle:
                Button {
                    Haptics.tap(.medium)
                    connection.connect()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Palette.sageDeep)
                        .frame(width: 52, height: 52)
                        .creamGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reconnect")
                .transition(.opacity)
            default:
                ProgressView()
                    .tint(Palette.sage)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Status

extension HostConnection {
    var statusNotice: String? {
        if case .failed(let reason) = phase { return reason }
        return notice
    }

    var shortState: String {
        switch phase {
        case .idle, .failed: "Offline"
        case .connecting, .authenticating, .negotiating: retryNumber > 0 ? "Reconnecting" : "Connecting"
        case .streaming:
            switch media {
            case .glance: "Glance"
            default: "Live"
            }
        }
    }

    /// State plus frame rate and latency (full screen and the pill's menu only).
    var statusText: String {
        guard phase == .streaming else { return shortState }
        return [shortState, fps.map { "\($0) fps" }, roundTripMs.map { "\($0) ms" }].compactMap { $0 }.joined(separator: " · ")
    }

    var statusColor: Color {
        switch phase {
        case .streaming: Palette.sage
        case .failed, .idle: Palette.terracotta
        default: Palette.blue
        }
    }
}

/// Small status light; fades slowly while connecting.
struct StatusDot: View {
    var color: Color
    var pulsing: Bool

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .phaseAnimator(pulsing ? [1.0, 0.35] : [1.0]) { dot, opacity in
                dot.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 1.2) }
    }
}

/// The compact pill at the top: Mac name and one-word state. Its menu holds everything else.
struct StatusPill: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var connection: HostConnection
    @Binding var pasteLink: Bool
    @Binding var scanning: Bool
    var preview = false

    @State private var details = false
    @AppStorage("pinnedMac") private var pinnedMac = ""

    private var state: String { preview ? "Live" : connection.shortState }
    private var offline: Bool { !preview && !connection.isActive }

    var body: some View {
        Menu {
            Section {
                ForEach(model.hosts.sorted { $0.id == pinnedMac && $1.id != pinnedMac }) { h in
                    Button { model.select(h) } label: {
                        Label(h.name, systemImage: h.id == connection.host.id ? "checkmark" : "desktopcomputer")
                    }
                }
                Button { scanning = true } label: { Label("Scan QR Code", systemImage: "qrcode.viewfinder") }
                Button { pasteLink = true } label: { Label("Pair with Link", systemImage: "link") }
            }
            Section {
                Button { details = true } label: { Label("Connection & Controls", systemImage: "slider.horizontal.3") }
                Button { pinnedMac = pinnedMac == connection.host.id ? "" : connection.host.id } label: {
                    Label(pinnedMac == connection.host.id ? "Unpin Mac" : "Pin Mac", systemImage: "pin")
                }
                Button { connection.connect() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
                if connection.isActive {
                    Button { connection.disconnect() } label: { Label("Disconnect", systemImage: "power") }
                }
                Button(role: .destructive) { model.forget(connection.host) } label: { Label("Forget This Mac", systemImage: "trash") }
            } header: {
                Text([connection.statusText, connection.route].compactMap { $0 }.joined(separator: " · "))
            }
        } label: {
            HStack(spacing: 8) {
                Text(connection.host.name)
                    .font(.rounded(.subheadline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(state)
                    .font(.subheadline)
                    .foregroundStyle(offline ? Palette.terracotta : Palette.secondary)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Palette.secondary.opacity(0.7))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Capsule())
            .creamGlass(in: Capsule(), interactive: true)
            .animation(.calm, value: state)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(connection.host.name), \(state)")
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $details) { ConnectionDetails(connection: connection) }
    }
}

struct EmptyHome: View {
    var body: some View {
        VStack(spacing: 0) {
            ConnectStep()
                .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 4)
    }
}

// MARK: - Shared bits

extension View {
    /// "Pairing link" alert that hands the URL to the model.
    func pairingLinkAlert(isPresented: Binding<Bool>, link: Binding<String>) -> some View {
        modifier(PairingLinkAlert(isPresented: isPresented, link: link))
    }
}

private struct PairingLinkAlert: ViewModifier {
    @EnvironmentObject var model: AppModel
    @Binding var isPresented: Bool
    @Binding var link: String

    func body(content: Content) -> some View {
        content.alert("Pairing link", isPresented: $isPresented) {
            TextField("c3direct://pair?…", text: $link)
            Button("Pair") {
                if let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)) { model.handle(url: url) }
                link = ""
            }
            Button("Cancel", role: .cancel) { link = "" }
        }
    }
}

enum Haptics {
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

/// Stand-in for the Mac screen in DEBUG previews.
struct FakeDesktop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0xC9D6C0), Color(hex: 0xDCE3E8), Color(hex: 0xEFDCCF)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.white.opacity(0.9))
                .padding(.horizontal, 40)
                .padding(.vertical, 26)
                .shadow(color: Palette.shadow.opacity(0.25), radius: 8, y: 3)
            Capsule().fill(Palette.ink.opacity(0.75)).frame(width: 150, height: 26).offset(y: 70)
        }
    }
}

private struct ConnectionDetails: View {
    @ObservedObject var connection: HostConnection
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tailscaleOnly") private var tailscaleOnly = false
    @AppStorage("lowDataScreen") private var lowData = false
    @AppStorage("adaptiveVideo") private var adaptive = true
    @AppStorage("pointerSpeed") private var speed = 1.0
    @AppStorage("leftHanded") private var leftHanded = false

    var body: some View {
        NavigationStack {
            Form {
                Section(connection.host.name) {
                    LabeledContent("Session", value: connection.shortState)
                    LabeledContent("Route", value: connection.route ?? "Unavailable")
                    if let ms = connection.roundTripMs { LabeledContent("Round trip", value: "\(ms) ms") }
                    if let ms = connection.authenticationMs { LabeledContent("Authenticated", value: "\(ms) ms") }
                    if let ms = connection.firstFrameMs { LabeledContent("First frame ready", value: "\(ms) ms") }
                    if let note = connection.statusNotice { Text(note).font(.footnote) }
                }
                if let info = connection.hostInfo {
                    Section("Permissions") {
                        check("Mac screen", info.permissions.screenRecording, "Allow Screen Recording in Mac System Settings.")
                        check("Mac control", info.permissions.accessibility, "Allow Accessibility in Mac System Settings.")
                    }
                    if info.supportsDisplaySelection == true && info.displays.count > 1 {
                        Section("Display · reconnects when changed") {
                            ForEach(info.displays) { screen in
                                Button {
                                    dismiss()
                                    connection.selectDisplay(screen)
                                } label: {
                                    let selected = connection.selectedDisplay.map { $0 == screen.id } ?? screen.isMain
                                    Label("\(screen.name) · \(screen.widthPoints) × \(screen.heightPoints)",
                                          systemImage: selected ? "checkmark.circle.fill" : "display")
                                }
                            }
                        }
                    }
                }
                Section("Trackpad speed") {
                    Slider(value: $speed, in: 0.5...2, step: 0.25) {
                        Text("Pointer speed")
                    } minimumValueLabel: { Image(systemName: "tortoise") }
                      maximumValueLabel: { Image(systemName: "hare") }
                    Toggle("Left-handed precision button", isOn: $leftHanded)
                    Text("Tap the scope on the trackpad for precise movement.").font(.footnote)
                }
                Section {
                    Toggle("Tailscale only", isOn: $tailscaleOnly)
                    Toggle("JPEG snapshots", isOn: $lowData)
                    Toggle("Adaptive video", isOn: $adaptive).disabled(lowData)
                    Button("Reconnect with these settings") {
                        dismiss()
                        connection.connect()
                    }
                } header: {
                    Text("Next connection")
                } footer: {
                    Text("Tailscale only skips LAN addresses for all Macs. Turn on Tailscale on both devices before scanning the code. JPEG snapshots use a lower frame rate.")
                }
                Section("About C3") {
                    Text("Direct edition based on C3 by Marcus Gibson")
                    Link("Based on Otoni by Ayush Goyal and the Otoni contributors", destination: URL(string: "https://github.com/ayush-goyal/otoni")!)
                    Link("MIT License", destination: URL(string: "https://github.com/andrewklingelhofer/c3/blob/main/LICENSE")!)
                }
            }
            .navigationTitle("Connection & Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func check(_ name: String, _ ok: Bool, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(name, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
            if !ok { Text(help).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}
