import AVFoundation
import SwiftUI

/// First run: welcome → microphone → connect. Calm crossfades only.
/// Finishes (and is never shown again) once a Mac is connected.
struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.showOtoniAccount) private var showAccount
    var onFinish: () -> Void
    @State private var step: Int

    init(startStep: Int = 0, onFinish: @escaping () -> Void) {
        _step = State(initialValue: startStep)
        self.onFinish = onFinish
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: WelcomeStep()
                case 1: MicStep()
                default: ConnectStep(onConnected: onFinish)
                }
            }
            .id(step)
            .transition(.opacity)
            .frame(maxHeight: .infinity)

            StepDots(count: 3, current: step)
                .padding(.bottom, 24)

            Group {
                if step < 2 {
                    Button("Continue") {
                        Haptics.tap(.light)
                        step += 1
                    }
                    .buttonStyle(PrimaryButtonStyle())
                } else {
                    // Pairing happens by scanning the Mac's QR code (or iCloud); keep the layout steady.
                    Color.clear.frame(height: 56)
                }
            }
            .transition(.opacity)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
        .overlay(alignment: .topTrailing) {
            if step == 0 {
                Button(action: showAccount) {
                    Label("Account", systemImage: "person.crop.circle")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
                .padding(.trailing, 24)
            }
        }
        .animation(.calm, value: step)
    }
}

// MARK: - Steps

/// Art, a big rounded title, one short line.
struct StepLayout<Extra: View>: View {
    var title: String
    var line: String
    var art: AnyView
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            art
                .accessibilityHidden(true)
            VStack(spacing: 10) {
                Text(title)
                    .font(.rounded(.largeTitle))
                    .foregroundStyle(Palette.ink)
                    .contentTransition(.opacity)
                Text(line)
                    .font(.body)
                    .foregroundStyle(Palette.secondary)
                    .contentTransition(.opacity)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 32)
            extra()
                .padding(.top, 18)
            Spacer(minLength: 0)
        }
    }
}

extension StepLayout where Extra == EmptyView {
    init(title: String, line: String, art: AnyView) {
        self.init(title: title, line: line, art: art) { EmptyView() }
    }
}

private struct WelcomeStep: View {
    var body: some View {
        StepLayout(title: "Otoni", line: "Talk to your Mac from anywhere.",
                   art: AnyView(BrandPebbles().frame(maxWidth: 340).frame(height: 300)))
    }
}

private struct MicStep: View {
    enum Status { case unknown, granted, denied }
    @State private var status: Status = .unknown

    var body: some View {
        StepLayout(title: "Allow your mic", line: "So Skydive can hear you.",
                   art: AnyView(SymbolBadge(symbol: status == .granted ? "checkmark" : "mic", tone: .mint))) {
            Group {
                switch status {
                case .unknown:
                    Button {
                        Haptics.tap(.light)
                        Task { await request() }
                    } label: {
                        Label("Allow", systemImage: "mic.fill")
                            .font(.rounded(.headline))
                            .foregroundStyle(Palette.sageDeep)
                            .padding(.horizontal, 22)
                            .frame(height: 46)
                            .creamGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                case .granted:
                    Label("Allowed", systemImage: "checkmark.circle.fill")
                        .font(.rounded(.headline))
                        .foregroundStyle(Palette.sageDeep)
                        .frame(height: 46)
                case .denied:
                    Text("You can turn it on later in Settings.")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                        .frame(height: 46)
                }
            }
            .transition(.opacity)
        }
        .animation(.calm, value: status)
        .onAppear(perform: refresh)
    }

    private func refresh() {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: status = .granted
        case .denied: status = .denied
        default: status = .unknown
        }
    }

    private func request() async {
        let mic = await AVAudioApplication.requestRecordPermission()
        status = mic ? .granted : .denied
        if mic { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }
}

/// "Open Otoni on your Mac." Also the screen you see later if no Mac is paired (with the brand pebbles, small).
struct ConnectStep: View {
    @EnvironmentObject var model: AppModel
    @State private var pasteLink = false
    @State private var link = ""
    var showsBrand = false
    var onConnected: () -> Void = {}

    private func art(connected: Bool) -> AnyView {
        if connected { return AnyView(SymbolBadge(symbol: "checkmark", tone: .mint)) }
        if showsBrand, Brand.pebbles != nil { return AnyView(BrandPebbles().frame(height: 150)) }
        return AnyView(SymbolBadge(symbol: "qrcode.viewfinder"))
    }

    private var connectedName: String? {
        if PreviewState.onboardingConnected { return "MacBook Pro" }
        if PreviewState.onboardingStep != nil || PreviewState.current == .empty { return nil }
        return model.connection?.host.name
    }

    var body: some View {
        let name = connectedName
        StepLayout(title: name ?? "Open Otoni on your Mac",
                   line: name == nil ? "Scan its QR code with your Camera." : "Connected",
                   art: art(connected: name != nil)) {
            if name == nil {
                VStack(spacing: 18) {
                    ProgressView()
                        .tint(Palette.sage)
                        .accessibilityLabel("Looking for your Mac")
                    Button("Pair with link") { pasteLink = true }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Palette.sageDeep)
                }
            }
        }
        .pairingLinkAlert(isPresented: $pasteLink, link: $link)
        .animation(.calm, value: name)
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            if PreviewState.onboardingStep == nil { model.autoConnect() }
        }
        .task(id: name) {
            guard name != nil, !PreviewState.onboardingConnected else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { onConnected() }
        }
    }
}

struct StepDots: View {
    var count: Int
    var current: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(i == current ? Palette.sageDeep : Palette.mint)
                    .frame(width: 7, height: 7)
            }
        }
        .animation(.calm, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}
