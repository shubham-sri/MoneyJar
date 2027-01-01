import AppKit
import MoneyJarCore
import MoneyJarUI
import SwiftUI

struct SyncView: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var connecting = false
    @ViewState private var toDisconnect: SyncPeer?
    @ViewState private var choosing: SyncPeer?

    var body: some View {
        Page(title: "iPhone", scrolls: false, hasAmounts: false) {} content: {
        Form {
            if store.peers.isEmpty {
                Section("Connect your iPhone") {
                    Text("See and add everything in MoneyJar from your iPhone. Changes go both ways over your own Wi-Fi, encrypted, without a server.")
                    Button("Connect an iPhone") { connecting = true }.buttonStyle(.primary)
                }
            } else {
                Section {
                    ForEach(store.peers) { peer in
                        LabeledContent {
                            Button("Disconnect…") { toDisconnect = peer }
                        } label: {
                            Text(peer.name)
                            Text(status(peer)).foregroundStyle(.secondary)
                        }
                        LabeledContent {
                            Button("Choose EMIs…") { choosing = peer }.accessibilityLabel("Choose EMIs to hide on \(peer.name)")
                        } label: {
                            Text("EMIs on \(peer.name)")
                            Text(emiStatus(peer)).foregroundStyle(.secondary)
                        }
                    }
                    Button("Connect another iPhone…") { connecting = true }
                } header: { Text("Connected") } footer: {
                    Footnote("Syncing happens while MoneyJar is open and unlocked on both, on the same Wi-Fi. If the same record was changed on both, the later change is kept.\n\nHiding an EMI keeps it, its payments and its reminders off that iPhone's screens from its next sync. It still syncs, so its totals match this Mac's.")
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        }
        .sheet(isPresented: $connecting, onDismiss: store.endConnectionOffer) { ConnectSheet() }
        .sheet(item: $choosing) { HiddenEMIsSheet(peer: $0) }
        .confirmationDialog("Disconnect \(toDisconnect?.name ?? "")?", isPresented: .init(get: { toDisconnect != nil }, set: { if !$0 { toDisconnect = nil } }),
                            presenting: toDisconnect) { peer in
            Button("Disconnect", role: .destructive) { store.disconnect(peer) }
        } message: { _ in Text("It can't sync any more. The data already on it stays there, locked by its own PIN.") }
    }

    private func emiStatus(_ peer: SyncPeer) -> String {
        if peer.hiddenEMIs.all { return "All hidden" }
        let loans = store.data.loans, hidden = loans.filter { peer.hiddenEMIs.hides($0.id) }.count
        return hidden == 0 ? "All shown" : "\(hidden) of \(loans.count) hidden"
    }

    private func status(_ peer: SyncPeer) -> String {
        guard let last = [store.lastSeen[peer.id], peer.lastSync].compactMap({ $0 }).max() else { return "Not synced yet" }
        return "Last synced \(last.formatted(date: .abbreviated, time: .shortened))"
    }
}

/// Which EMIs one iPhone keeps off its screens.
struct HiddenEMIsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let peer: SyncPeer
    @ViewState private var hidden: HiddenEMIs

    init(peer: SyncPeer) {
        self.peer = peer
        _hidden = ViewState(initialValue: peer.hiddenEMIs)
    }

    var body: some View {
        SheetFrame(title: "EMIs on \(peer.name)", width: 440, buttons: SheetButtons(confirm: "Save", cancel: { dismiss() }) {
            store.setHiddenEMIs(hidden, for: peer.id)
            dismiss()
        }) {
            Toggle("Hide all EMIs, including new ones", isOn: $hidden.all)
            if !hidden.all {
                Field(label: "Hide only these") {
                    VStack(alignment: .leading, spacing: 10) {
                        if store.data.loans.isEmpty { Text("You haven't added any EMIs.").foregroundStyle(.secondary) }
                        ForEach(store.data.loans) { loan in
                            Toggle(isOn: .init(get: { hidden.loans.contains(loan.id) }, set: { if $0 { hidden.loans.insert(loan.id) } else { hidden.loans.remove(loan.id) } })) {
                                Text(loan.name.isEmpty ? loan.provider : "\(loan.name), \(loan.provider)")
                            }
                        }
                    }
                }
            }
            Footnote("Hidden EMIs still count in that iPhone's totals. The change shows after its next sync.")
        }
    }
}

struct ConnectSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ViewState private var method = PairingOffer.Method.password
    @ViewState private var password = ""
    @ViewState private var again = ""
    @ViewState private var hidesEMIs = false

    private var ready: Bool { method == .key || (password.count >= PairingOffer.minimumPassword && password == again) }
    private var problem: String? {
        if !password.isEmpty && password.count < PairingOffer.minimumPassword { return "Use at least \(PairingOffer.minimumPassword) characters." }
        return !again.isEmpty && again != password ? "The two passwords don't match." : nil
    }

    var body: some View {
        if let peer = store.justConnected {
            SheetFrame(title: "\(peer.name) is connected", width: 440, buttons: SheetButtons(confirm: "Done", cancel: { dismiss() }) { dismiss() }) {
                Text("It syncs whenever MoneyJar is open and unlocked on both.").foregroundStyle(.secondary)
            }
        } else if let offer = store.offer {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                if offer.isOpen(at: timeline.date) { code(offer, now: timeline.date) } else { expired(offer) }
            }
        } else { choose }
    }

    private var choose: some View {
        SheetFrame(title: "Connect an iPhone", width: 440, buttons: SheetButtons(confirm: "Show QR code", disabled: !ready, cancel: { dismiss() }) { start() }) {
            Field(label: "Approve the iPhone with") {
                Picker("Approve the iPhone with", selection: $method) {
                    Text("A password").tag(PairingOffer.Method.password)
                    Text("A one-time key").tag(PairingOffer.Method.key)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            if method == .password {
                Field(label: "Password") { TextBox(label: "Password", text: $password, prompt: "At least \(PairingOffer.minimumPassword) characters", secure: true) }
                Field(label: "Type it again", hint: problem ?? "You'll type it once on the iPhone. It isn't your PIN.", isError: problem != nil) {
                    TextBox(label: "Type it again", text: $again, secure: true)
                }
            } else {
                Footnote("MoneyJar makes a key and shows it beside the QR code. You'll type it on the iPhone.")
            }
            Toggle("Hide all EMIs and their payments on this iPhone", isOn: $hidesEMIs)
        }
    }

    private func code(_ offer: PairingOffer, now: Date) -> some View {
        SheetFrame(title: "Scan with your iPhone", width: 440, buttons: SheetButtons(confirm: "Copy code instead", disabled: store.link == nil, cancel: { dismiss() }) { copy(store.link?.text ?? "") }) {
            VStack(spacing: 14) {
                Text("In MoneyJar on your iPhone, open Settings, tap Connect to your Mac, and scan this.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                Group {
                    if let link = store.link, let qr = QRCode.image(for: link.text) {
                        Image(nsImage: qr).interpolation(.none).resizable().accessibilityLabel("QR code to connect an iPhone")
                    } else { ProgressView() }
                }
                .frame(width: 230, height: 230)
                .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line) }
                if offer.method == .key {
                    HStack(spacing: 10) {
                        Text(offer.secret).font(.title2.weight(.semibold).monospaced()).textSelection(.enabled)
                        Button("Copy") { copy(offer.secret) }.buttonStyle(.textLink)
                    }
                } else { Text("Then type the password you just chose.") }
                let left = max(0, Int(offer.expires.timeIntervalSince(now)))
                Text("Works once, for another \(left / 60):\(String(format: "%02d", left % 60))").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func expired(_ offer: PairingOffer) -> some View {
        SheetFrame(title: "This code no longer works", width: 440, buttons: SheetButtons(confirm: "Make a new code", cancel: { dismiss() }) { store.endConnectionOffer() }) {
            Text(offer.triesLeft == 0 ? "The wrong \(offer.method == .key ? "key" : "password") was entered too many times." : "It's only valid for five minutes.")
                .foregroundStyle(.secondary)
        }
    }

    private func start() {
        guard let offer = method == .key ? .key() : PairingOffer.password(password) else { return }
        store.offerConnection(offer, hidesEMIs: hidesEMIs)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
