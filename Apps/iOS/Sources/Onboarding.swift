import SwiftUI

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

struct ConnectStep: View {
    @EnvironmentObject var model: AppModel
    @State private var pasteLink = false
    @State private var scanning = false
    @State private var link = ""

    var body: some View {
        StepLayout(title: "Open C3 on your Mac",
                   line: "Scan the code and approve this device on the Mac. For access away from home, connect both devices to Tailscale first.",
                   art: AnyView(BrandMark().frame(height: 150))) {
            VStack(spacing: 18) {
                Button {
                    Haptics.tap(.light)
                    scanning = true
                } label: {
                    Label("Scan QR Code", systemImage: "qrcode.viewfinder")
                        .font(.rounded(.headline))
                        .foregroundStyle(Palette.sageDeep)
                        .padding(.horizontal, 22)
                        .frame(height: 46)
                        .creamGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                Button("Pair with link") { pasteLink = true }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.sageDeep)
            }
        }
        .pairingLinkAlert(isPresented: $pasteLink, link: $link)
        .pairingScanner(isPresented: $scanning, model: model)
    }
}
