import SwiftUI
import TetherCore

/// Bottom controls (voice only): a Stop chip while Skydive works, a tiny status line, and the voice
/// bar. Collapsed it's a small "Talk" pill (nothing is sent); it expands into a wide live waveform
/// while you talk. Tap to expand / collapse. Macs without Otoni Microphone get an update note.
struct ControlBar: View {
    @ObservedObject var connection: HostConnection
    @ObservedObject var audio: SessionAudio
    var preview = false
    var compact = false

    private var connected: Bool { preview || connection.phase == .streaming || connection.phase == .negotiating }
    /// Connected to a Mac whose Otoni can't take live voice (too old).
    private var needsUpdate: Bool { !preview && connection.phase == .streaming && connection.voice?.available != true }
    private var expanded: Bool { PreviewState.current.expandedVoice || audio.expanded }
    private var working: Bool { connection.skydive?.isWorking == true || PreviewState.current == .working }

    private var status: String? {
        guard expanded else { return nil }
        let s = PreviewState.current == .connecting ? "Connecting…" : (connection.skydive?.status ?? "")
        if s.hasPrefix("Connecting") || s.hasPrefix("Starting voice") { return "Connecting to Skydive…" }
        if working { return "Working…" }
        return "Listening"
    }

    var body: some View {
        VStack(spacing: 10) {
            if working {
                Button {
                    Haptics.tap(.heavy)
                    connection.send(.action(.stopAgent))
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.rounded(.subheadline))
                        .foregroundStyle(Palette.terracotta)
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .creamGlass(in: Capsule(), strength: compact ? 0.85 : 0.6, interactive: true)
                .accessibilityLabel("Stop Skydive")
                .transition(.opacity)
            }

            if let status {
                Text(status)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(compact ? .white.opacity(0.8) : Palette.secondary)
                    .id(status)
                    .transition(.opacity)
            }

            if needsUpdate {
                Label("Update Otoni on your Mac", systemImage: "arrow.down.circle")
                    .font(.rounded(.subheadline, .medium))
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 18)
                    .frame(height: 46)
                    .creamGlass(in: Capsule(), strength: compact ? 0.85 : 0.6)
                    .transition(.opacity)
            } else {
                VoiceBar(voice: audio.voice, expanded: expanded, working: working,
                         fakeLevels: PreviewState.current.expandedVoice, compact: compact)
                    .opacity(connected ? 1 : 0.5)
                    .onTapGesture {
                        guard connected else { return }
                        Haptics.tap(.medium)
                        audio.toggle()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(expanded ? "Stop talking" : "Talk")
                    .accessibilityValue(status ?? "")
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, compact ? 4 : 8)
        .animation(.calm, value: working)
        .animation(.calm, value: status)
        .animation(.calm, value: needsUpdate)
        .animation(.calm, value: connected)
        .animation(.easeInOut(duration: 0.35), value: expanded)
    }
}

// MARK: - Voice bar

/// Whitish Liquid Glass with a soft static glow. Collapsed: a small centered "Talk" pill.
/// Expanded: a wide capsule, mic on the left and a live waveform filling the rest.
struct VoiceBar: View {
    let voice: VoiceStreamer
    var expanded: Bool
    var working: Bool
    var fakeLevels = false
    var compact = false

    private var height: CGFloat { expanded ? (compact ? 60 : 76) : (compact ? 56 : 72) }

    var body: some View {
        HStack(spacing: expanded ? (compact ? 12 : 16) : 14) {
            Image(systemName: "mic.fill")
                .font(.system(size: expanded ? (compact ? 18 : 21) : (compact ? 18 : 22), weight: .semibold))
                .foregroundStyle(Palette.sageDeep)
                .frame(width: expanded ? (compact ? 36 : 44) : (compact ? 38 : 48), height: expanded ? (compact ? 36 : 44) : (compact ? 38 : 48))
                .background(Circle().fill(Palette.mint.opacity(0.55)))

            if expanded {
                Waveform(voice: voice, working: working, fakeLevels: fakeLevels, maxBar: height - (compact ? 26 : 32))
                    .transition(.opacity)
            } else {
                Text("Talk")
                    .font(.system(size: compact ? 17 : 21, weight: .semibold, design: .rounded))
                    .foregroundStyle(Palette.ink)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .padding(.leading, expanded ? (compact ? 12 : 16) : 12)
        .padding(.trailing, expanded ? (compact ? 18 : 24) : 34)
        .frame(minWidth: expanded ? nil : (compact ? 170 : 210), maxWidth: expanded ? .infinity : nil, alignment: .leading)
        .frame(height: height)
        .contentShape(Capsule())
        .background {
            // Soft white glow (static blur, never animated).
            Capsule()
                .fill(.white.opacity(compact ? 0.15 : 0.9))
                .padding(-6)
                .blur(radius: 16)
        }
        .glassEffect(.regular.tint(.white.opacity(compact ? 0.8 : 0.4)).interactive(), in: .capsule)
        .shadow(color: Palette.shadow.opacity(compact ? 0 : 0.18), radius: 18, y: 8)
        .frame(maxWidth: .infinity)
    }
}

/// Thin rounded bars following the last ~1.7 s of mic level, newest on the right.
/// While Skydive works, a mint shimmer drifts across.
private struct Waveform: View {
    @ObservedObject var voice: VoiceStreamer
    var working: Bool
    var fakeLevels: Bool
    var maxBar: CGFloat

    private static let count = 42
    @State private var samples = [CGFloat](repeating: 0, count: Waveform.count)
    @State private var shimmer = false
    @State private var tick = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                LinearGradient(colors: [Palette.sage, Palette.blue], startPoint: .leading, endPoint: .trailing)
                    .mask(bars)
                if working {
                    LinearGradient(colors: [Palette.mint.opacity(0), Color.white.opacity(0.95), Palette.mint.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: w * 0.35)
                        .offset(x: shimmer ? w * 0.7 : -w * 0.7)
                        .mask(bars)
                        .onAppear {
                            shimmer = false
                            withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) { shimmer = true }
                        }
                        .transition(.opacity)
                }
            }
            .frame(width: w, height: geo.size.height)
        }
        .onChange(of: voice.level) { _, l in push(CGFloat(l)) }
        .task(id: fakeLevels) {
            // DEBUG previews only: fake a voice so screenshots show a living waveform.
            while fakeLevels, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(45))
                tick += 1
                let t = Double(tick) * 0.045
                push(CGFloat(max(0, 0.22 + 0.2 * sin(t * 5.1) * sin(t * 1.3) + Double.random(in: -0.08...0.12))))
            }
        }
        .animation(.calm, value: working)
    }

    private var bars: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(0..<Waveform.count, id: \.self) { i in
                Capsule()
                    .frame(width: 3, height: height(samples[i]))
                    .frame(maxWidth: .infinity)
            }
        }
        .animation(.easeOut(duration: 0.08), value: samples)
    }

    private func height(_ level: CGFloat) -> CGFloat {
        // Speech peaks ~0.1–0.5: lift quiet sounds so the bars feel alive. Never below a short bar.
        let a = min(1, sqrt(max(0, level)) * 1.35)
        return 8 + (maxBar - 8) * a
    }

    private func push(_ level: CGFloat) {
        samples.removeFirst()
        samples.append(level)
    }
}
