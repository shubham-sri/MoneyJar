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
            Form {
                if let link { approve(link) } else { scan }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden).background(Theme.page.ignoresSafeArea())
            .navigationTitle("Connect to your Mac").smallTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(Theme.accent)
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder private var scan: some View {
        Section {
            #if os(iOS)
            Scanner { read($0) }.frame(height: 300).listRowInsets(EdgeInsets())
            #else
            Text("The camera view goes here.")
            #endif
        } footer: {
            Text(message ?? "On your Mac, open MoneyJar, choose iPhone in the sidebar, then Connect an iPhone. Point this at the QR code.")
                .foregroundStyle(message == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.spent))
        }
        Section("Can't scan it?") {
            TextField("Paste the code copied on your Mac", text: $pasted).plainTyping()
            Button("Use this code") { read(pasted) }.disabled(pasted.isEmpty)
        }
    }

    private func approve(_ link: PairingLink) -> some View {
        Section {
            LabeledContent("Mac", value: link.macName)
            SecureField("Password or key from your Mac", text: $secret).plainTyping().onSubmit { connect(link) }.disabled(busy)
            Button { connect(link) } label: {
                HStack { Text(busy ? "Connecting…" : "Connect and sync"); if busy { Spacer(); ProgressView() } }
            }
            .disabled(secret.isEmpty || busy)
            Button("Scan a different code") { self.link = nil; message = nil; secret = "" }.disabled(busy)
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if let message { Text(message).foregroundStyle(Theme.spent) }
                Text("What's on this iPhone and what's on your Mac are combined, on both. If iOS asks to find devices on your local network, allow it.")
            }
        }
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
