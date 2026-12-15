import SwiftUI
import TetherCore

/// Onboarding until a Mac is paired; then one screen: the Mac name, your Mac's screen in the middle,
/// Skydive's words below it, and the voice bar at the bottom.
struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("onboardingComplete") private var onboardingComplete = false
    @State private var showAccount = false
    @StateObject private var audio = SessionAudio()
    @State private var previewConnection: HostConnection?

    private var showOnboarding: Bool {
        if PreviewState.onboardingStep != nil { return true }
        return !onboardingComplete && PreviewState.current == .off
    }

    var body: some View {
        ZStack {
            Backdrop()
            Group {
                if showOnboarding {
                    OnboardingView(startStep: PreviewState.onboardingStep ?? 0) { onboardingComplete = true }
                } else if PreviewState.current == .empty {
                    EmptyHome()
                } else if let c = previewConnection ?? model.connection {
                    SessionHome(connection: c, audio: audio)
                        .id(c.host.id)
                } else {
                    EmptyHome()
                }
            }
            .transition(.opacity)
        }
        .environment(\.showOtoniAccount, { showAccount = true })
        .sheet(isPresented: $showAccount) {
            ScrollView { OtoniAccountView().frame(maxWidth: .infinity) }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .animation(.calm, value: showOnboarding)
        .animation(.calm, value: model.connection?.host.id)
        .onChange(of: model.connection?.host.id) { _, id in
            if id == nil { audio.sync(nil, active: true) }
        }
        .onAppear {
            // People who paired before onboarding existed skip it.
            if !model.hosts.isEmpty { onboardingComplete = true }
        }
        .task {
            #if DEBUG
            if PreviewState.current.fakesSession, let h = PreviewState.fakeHost() {
                previewConnection = HostConnection(host: h, identity: model.identity)
            }
            #endif
        }
    }
}

extension EnvironmentValues {
    @Entry var showOtoniAccount: () -> Void = {}
}

// MARK: - Connected

struct SessionHome: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var connection: HostConnection
    @ObservedObject var audio: SessionAudio
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var fullscreen = false
    /// Full screen was entered by rotating to landscape, so rotating back exits it.
    @State private var byRotation = false
    @State private var pasteLink = false
    @State private var link = ""

    private var isPreview: Bool { connection.host.id == "preview" }
    private var canGoFullscreen: Bool { connection.phase == .streaming || isPreview }

    var body: some View {
        VStack(spacing: 0) {
            StatusPill(connection: connection, pasteLink: $pasteLink, preview: isPreview)
                .padding(.horizontal, 20)
                .padding(.top, 6)
            ZStack {
                screenCard
                    .frame(maxHeight: .infinity, alignment: .center)
                Captions(connection: connection, audio: audio, preview: isPreview)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ControlBar(connection: connection, audio: audio, preview: isPreview)
        }
        .fullScreenCover(isPresented: $fullscreen, onDismiss: { byRotation = false }) {
            FullscreenView(connection: connection, audio: audio, exitOnPortrait: byRotation)
                .environmentObject(model)
        }
        .pairingLinkAlert(isPresented: $pasteLink, link: $link)
        .onAppear {
            sync()
            if verticalSizeClass == .compact { enterByRotation() }
            if PreviewState.current == .fullscreen { fullscreen = true }
        }
        .onChange(of: connection.phase) { _, _ in sync() }
        .onChange(of: connection.voice) { _, v in
            guard !isPreview else { return }
            audio.voiceStatusChanged(v)
            sync()
        }
        .onChange(of: scenePhase) { _, _ in sync() }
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

    private func sync() {
        guard !isPreview else { return }
        // Background or inactive: stop at once so no Skydive usage is wasted; resume when active.
        audio.sync(connection, active: scenePhase == .active)
    }

    // MARK: Screen

    /// The Mac screen's shape: the real stream's aspect when we know it, else 16:10.
    private var aspect: CGFloat {
        if let s = connection.relayedVideoSize, s.width > 0, s.height > 0 { return s.width / s.height }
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
                    RemoteScreenView(track: connection.videoTrack, image: connection.glanceImage,
                                     sink: connection.media == .relayed ? connection.videoSink : nil,
                                     sinkSize: connection.relayedVideoSize, interactive: false)
                }
            }
            .background(Color(hex: 0x1E221D).opacity(connection.phase == .streaming || isPreview ? 1 : 0))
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
            if let notice = connection.notice {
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
    /// One word: Live / Relay / Glance / Connecting / Offline.
    var shortState: String {
        switch phase {
        case .idle, .failed: "Offline"
        case .connecting, .authenticating, .negotiating: "Connecting"
        case .streaming:
            switch media {
            case .glance: "Glance"
            case .relayed: "Relay"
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
    @Environment(\.showOtoniAccount) private var showAccount
    @EnvironmentObject var model: AppModel
    @ObservedObject var connection: HostConnection
    @Binding var pasteLink: Bool
    var preview = false

    private var state: String { preview ? "Live" : connection.shortState }
    private var offline: Bool { !preview && !connection.isActive }

    var body: some View {
        Menu {
            Section {
                Button {
                    Haptics.tap(.medium)
                    connection.send(.skydive(.open))
                } label: { Label("Open Skydive", systemImage: "sparkles") }
            }
            Section {
                ForEach(model.hosts) { h in
                    Button { model.select(h) } label: {
                        Label(h.name, systemImage: h.id == connection.host.id ? "checkmark" : "desktopcomputer")
                    }
                }
                Button { pasteLink = true } label: { Label("Pair with Link", systemImage: "link") }
            }
            Section {
                Button(action: showAccount) { Label("Otoni Account", systemImage: "person.crop.circle") }
                Button { connection.connect() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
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
    }
}

// MARK: - Captions

/// Transient captions: Skydive's latest words, calm, fading ~4 s after they stop changing.
struct Captions: View {
    @ObservedObject var connection: HostConnection
    @ObservedObject var audio: SessionAudio
    var preview = false

    @State private var caption: String?

    /// Skydive status strings: never shown as captions.
    private static let statusLines: Set<String> = [
        "talk or type", "listening…", "listening...", "listening", "control computer", "speak to skydive", "stop skydive",
        "working", "working…", "connecting…", "starting voice…",
    ]

    private var latestCaption: String? {
        (preview ? PreviewState.captions : (connection.skydive?.lines ?? []))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last { !$0.isEmpty && !Self.statusLines.contains($0.lowercased()) }
    }

    var body: some View {
        VStack(spacing: 12) {
            if let caption {
                Text(caption)
                    .font(.rounded(.title3, .medium))
                    .foregroundStyle(Palette.ink)
                    .id(caption)
                    .transition(.opacity)
                    .accessibilityLabel("Skydive: \(caption)")
            }
            if let err = audio.voiceError {
                Label(err, systemImage: "exclamationmark.circle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.terracotta)
                    .lineLimit(2)
                    .transition(.opacity)
            }
        }
        .multilineTextAlignment(.center)
        .lineLimit(3)
        .frame(maxWidth: .infinity)
        .animation(.calm, value: caption)
        .task(id: latestCaption) {
            caption = latestCaption
            guard caption != nil, !preview else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { caption = nil }
        }
    }
}

// MARK: - No Mac

/// Shown after onboarding if every Mac was forgotten.
struct EmptyHome: View {
    @Environment(\.showOtoniAccount) private var showAccount

    var body: some View {
        VStack(spacing: 0) {
            ConnectStep(showsBrand: true)
                .frame(maxHeight: .infinity)
            Button(action: showAccount) {
                Label("Otoni Account", systemImage: "person.crop.circle")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .frame(minHeight: 44)
            }
            .padding(.top, 6)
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
            TextField("otoni://pair?…", text: $link)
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
