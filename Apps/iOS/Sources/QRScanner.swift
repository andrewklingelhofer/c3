import SwiftUI
import VisionKit

/// Scans the pairing QR code shown by Otoni on the Mac, inside the app. The link never leaves Otoni,
/// so no other app can intercept it and no extra confirmation is needed.
struct QRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onScan: (URL) -> Void

    private var available: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        ZStack(alignment: .top) {
            if available {
                ScannerView { url in
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    dismiss()
                    onScan(url)
                }
                .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
                VStack(spacing: 10) {
                    Image(systemName: "camera.fill").font(.largeTitle)
                    Text(DataScannerViewController.isSupported ? "Allow camera access in Settings to scan." : "This device can't scan QR codes.")
                        .multilineTextAlignment(.center)
                    Text("You can still pair with the link instead.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .foregroundStyle(.white)
                .padding(32)
                .frame(maxHeight: .infinity)
            }
            HStack {
                Text("Scan the QR code on your Mac")
                    .font(.rounded(.headline))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .shadow(radius: 6)
        }
    }
}

private struct ScannerView: UIViewControllerRepresentable {
    var onScan: (URL) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .fast,
            isHighlightingEnabled: true
        )
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onScan: (URL) -> Void
        private var done = false
        init(onScan: @escaping (URL) -> Void) { self.onScan = onScan }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for case .barcode(let code) in items {
                // Only Otoni pairing codes; anything else is ignored and scanning continues.
                guard let text = code.payloadStringValue, let url = URL(string: text),
                      url.scheme == "otoni", url.host == "pair" else { continue }
                done = true
                scanner.stopScanning()
                onScan(url)
                return
            }
        }
    }
}

extension View {
    /// Presents the scanner; a scanned code pairs straight away (it came from inside the app).
    func pairingScanner(isPresented: Binding<Bool>, model: AppModel) -> some View {
        fullScreenCover(isPresented: isPresented) {
            QRScannerSheet { url in model.handle(url: url) }
        }
    }
}
