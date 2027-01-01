import MoneyJarCore
import MoneyJarUI
import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit
import Vision
import VisionKit
#endif

/// Scan the Mac's QR code, then prove it's you with the password or key.
struct ConnectScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @ViewState private var link: PairingLink?
    @ViewState private var pasted = ""
    @ViewState private var secret = ""
    @ViewState private var message: String?
    @ViewState private var busy = false

    init(link: PairingLink? = nil) { _link = ViewState(initialValue: link) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { if let link { approve(link) } else { scan } }
                    .padding(16).frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.page.ignoresSafeArea())
            .navigationTitle("Connect to your Mac").smallTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(Theme.accent)
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder private var scan: some View {
        Group {
            #if os(iOS)
            Scanner { read($0) }
            #else
            Theme.sidebar
            #endif
        }
        .frame(height: 300)
        .overlay { ScanFrame().stroke(.white, style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round)).frame(width: 190, height: 190).allowsHitTesting(false).accessibilityHidden(true) }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        if let message { problem(message) }
        VStack(spacing: 14) {
            StepRow(1, "On your Mac, open MoneyJar and choose Phone in the sidebar.")
            StepRow(2, "Click Connect a phone, then Show QR code.")
            StepRow(3, "Point this camera at the code.")
        }
        Card(title: "Can't scan it?") {
            TextField("Code from your Mac", text: $pasted, prompt: Text("Paste the code copied on your Mac")).entryBox().plainTyping()
            Button("Use this code") { read(pasted) }.disabled(pasted.isEmpty)
        }
    }

    @ViewBuilder private func approve(_ link: PairingLink) -> some View {
        VStack(spacing: 20) {
            ConnectPicture().padding(.top, 12)
            VStack(spacing: 6) {
                Text(link.macName).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text("Type the password you chose on this Mac, or the key it shows.").foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        VStack(alignment: .leading, spacing: 12) {
            SecureField("Password or key from your Mac", text: $secret, prompt: Text("Password or key")).entryBox().plainTyping().onSubmit { connect(link) }.disabled(busy)
            if let message { problem(message) }
            Button { connect(link) } label: {
                HStack(spacing: 10) {
                    if busy { ProgressView().tint(.white) }
                    Text(busy ? "Connecting…" : "Connect and sync").fontWeight(.semibold)
                }
                .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 50)
                .background(Theme.accentFill, in: RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain).disabled(secret.isEmpty || busy)
            Button("Scan a different code") { self.link = nil; message = nil; secret = "" }.frame(maxWidth: .infinity, minHeight: 44).disabled(busy)
        }
        Text("What's on this iPhone and what's on your Mac are combined, on both. If iOS asks to find devices on your local network, allow it.")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle").foregroundStyle(Theme.spent)
    }

    private func read(_ text: String) {
        do { link = try PairingLink(text); message = nil } catch { message = error.localizedDescription }
    }

    private func connect(_ link: PairingLink) {
        guard !busy, !secret.isEmpty else { return }
        busy = true
        Task {
            message = await store.connect(link, secret: secret)
            busy = false
            if message == nil { dismiss() } else { secret = "" }
        }
    }
}

private extension View {
    func entryBox() -> some View {
        textFieldStyle(.plain).labelsHidden().padding(.horizontal, 14).frame(height: 50)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.line) }
    }
}

/// The four corners that show where to hold the code.
private struct ScanFrame: Shape {
    func path(in r: CGRect) -> Path {
        let side: CGFloat = 34, bend: CGFloat = 14
        var path = Path()
        for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1, 1), (r.maxX, r.maxY, -1, -1), (r.minX, r.maxY, 1, -1)] {
            path.move(to: .init(x: x, y: y + side * dy))
            path.addLine(to: .init(x: x, y: y + bend * dy))
            path.addQuadCurve(to: .init(x: x + bend * dx, y: y), control: .init(x: x, y: y))
            path.addLine(to: .init(x: x + side * dx, y: y))
        }
        return path
    }
}

#if os(iOS)
private struct Scanner: View {
    let found: (String) -> Void
    @ViewState private var allowed: Bool?

    var body: some View {
        Group {
            if allowed == true && DataScannerViewController.isSupported {
                Camera(found: found)
            } else if allowed == false {
                VStack(spacing: 12) {
                    Text("MoneyJar can't use the camera.")
                    Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if allowed == true {
                Text("This device can't scan codes. Paste the code below.").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { Color.black }
        }
        .task { allowed = await AVCaptureDevice.requestAccess(for: .video) }
    }
}

private struct Camera: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        // Scanning can only start once the view is on screen.
        Task {
            for _ in 0..<20 where !scanner.isScanning {
                if scanner.viewIfLoaded?.window != nil { try? scanner.startScanning() }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems {
                if let text = code.payloadStringValue { found(text); return }
            }
        }
    }
}
#endif
