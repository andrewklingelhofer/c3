import SwiftUI
import OtoniCore

/// Full-screen player, like a video app: black, the Mac's screen edge to edge (letterboxed),
/// no status bar or home indicator. Controls (close, status, a small voice pill) fade out after 3 s
/// and come back on tap. Voice and Stop stay available while in use. Touch control works throughout (tap = click, etc.).
/// Rotating back to portrait exits when it was entered by rotating to landscape.
struct FullscreenView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var connection: HostConnection
    @ObservedObject var audio: SessionAudio
    var exitOnPortrait = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var chrome = true
    @State private var hideTask: Task<Void, Never>?

    private var preview: Bool { connection.host.id == "preview" }
    private var status: String { preview ? "Live · 60 fps · 18 ms" : connection.statusText }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Group {
                ZStack {
                    RemoteScreenView(track: connection.videoTrack, image: connection.glanceImage,
                                     sink: connection.media == .relayed ? connection.videoSink : nil,
                                     sinkSize: connection.relayedVideoSize, interactive: connection.phase == .streaming && connection.skydive?.isWorking != true,
                                     send: { connection.send($0) })
                    if preview {
                        // DEBUG preview: a stand-in picture over the real (empty) touch surface.
                        FakeDesktop().aspectRatio(16.0 / 10.0, contentMode: .fit).allowsHitTesting(false)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .simultaneousGesture(TapGesture().onEnded { showChrome() })

            if chrome || audio.expanded || connection.skydive?.isWorking == true {
                controls.transition(.opacity)
            }
        }
        .animation(.calm, value: chrome)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear(perform: showChrome)
        .onChange(of: audio.expanded) { _, _ in showChrome() }
        .onChange(of: audio.voiceError) { _, _ in showChrome() }
        .onChange(of: connection.skydive?.isWorking) { _, _ in showChrome() }
        .onDisappear { hideTask?.cancel() }
        .onChange(of: verticalSizeClass) { _, c in
            if c == .regular, exitOnPortrait { dismiss() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            if exitOnPortrait, UIDevice.current.orientation == .portrait { dismiss() }
        }
        .onChange(of: connection.phase) { _, p in if p != .streaming && !preview { dismiss() } }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    Haptics.tap(.light)
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Palette.sageDeep)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .creamGlass(in: Circle(), tint: .white, strength: 0.85, interactive: true)
                .accessibilityLabel("Close")

                Spacer()

                Text(status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .monospacedDigit()
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .creamGlass(in: Capsule(), tint: .white, strength: 0.85)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .opacity(chrome ? 1 : 0)
            .allowsHitTesting(chrome)
            .accessibilityHidden(!chrome)

            Spacer(minLength: 0)
                .allowsHitTesting(false)

            ControlBar(connection: connection, audio: audio, preview: preview, compact: true)
                .frame(maxWidth: 560)
                .simultaneousGesture(TapGesture().onEnded { showChrome() })
        }
    }

    /// Show the controls, then fade them out after 3 s.
    private func showChrome() {
        chrome = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { chrome = false }
        }
    }
}
