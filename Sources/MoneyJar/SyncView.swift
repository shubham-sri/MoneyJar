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
        Page(title: "Phone", hasAmounts: false) {
            if !store.peers.isEmpty { Button("Connect another phone") { connecting = true }.buttonStyle(.secondary) }
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                if store.peers.isEmpty { start } else {
                    ForEach(store.peers, content: card)
                    Footnote("Syncing happens while MoneyJar is open and unlocked on both, on the same Wi-Fi. If the same record was changed on both, the later change is kept.\n\nYou can choose which EMIs a phone shows. The others, their payments and their reminders stay off its screens, but still count in its totals.")
                        .font(.callout)
                }
            }
            .frame(maxWidth: 720).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $connecting, onDismiss: store.endConnectionOffer) { ConnectSheet() }
        .sheet(item: $choosing) { HiddenEMIsSheet(peer: $0) }
        .confirmationDialog("Disconnect \(toDisconnect?.name ?? "")?", isPresented: .init(get: { toDisconnect != nil }, set: { if !$0 { toDisconnect = nil } }),
                            presenting: toDisconnect) { peer in
            Button("Disconnect", role: .destructive) { store.disconnect(peer) }
        } message: { _ in Text("It can't sync any more. The data already on it stays there, locked by its own PIN.") }
    }

    private var start: some View {
        VStack(spacing: 0) {
            ConnectPicture().frame(maxWidth: .infinity).padding(.vertical, 36).background(Theme.accent.opacity(0.09))
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connect your phone").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text("See and add everything in MoneyJar from your iPhone or Android phone. Changes go both ways over your own Wi-Fi, encrypted, without a server.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 12) {
                    StepRow(1, "Install MoneyJar on the phone and join the same Wi-Fi as this Mac.")
                    StepRow(2, "Choose a password or a one-time key here.")
                    StepRow(3, "Scan the QR code with the phone.")
                }
                Button("Connect a phone") { connecting = true }.buttonStyle(.primary)
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
    }

    private func card(_ peer: SyncPeer) -> some View {
        Card {
            HStack(spacing: 14) {
                Image(systemName: "iphone").font(.system(size: 22)).foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44).background(Theme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 11)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(peer.name).font(.headline)
                    Text(status(peer)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Button("Disconnect…") { toDisconnect = peer }.buttonStyle(.danger).accessibilityLabel("Disconnect \(peer.name)")
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("EMIs on this phone")
                    Text(emiStatus(peer)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Button("Choose EMIs…") { choosing = peer }.buttonStyle(.secondary).accessibilityLabel("Choose EMIs to show on \(peer.name)")
            }
        }
    }

    private func emiStatus(_ peer: SyncPeer) -> String {
        let loans = store.data.loans, shown = loans.filter { !peer.hiddenEMIs.hides($0.id) }.count
        return peer.hiddenEMIs.all ? "None shown" : shown == loans.count ? "All shown" : "\(shown) of \(loans.count) shown"
    }

    private func status(_ peer: SyncPeer) -> String {
        guard let last = [store.lastSeen[peer.id], peer.lastSync].compactMap({ $0 }).max() else { return "Not synced yet" }
        return "Last synced \(last.formatted(date: .abbreviated, time: .shortened))"
    }
}

/// Which EMIs one phone shows. Stored the other way round, so that new EMIs show unless all are off.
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
            ShowEMIsToggle(isOn: .init(get: { !hidden.all }, set: { hidden.all = !$0 }), detail: "Turn this off to keep every EMI off the phone, including ones you add later.")
            if !hidden.all && !store.data.loans.isEmpty {
                Field(label: "Show these") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(store.data.loans) { loan in
                            Toggle(isOn: .init(get: { !hidden.loans.contains(loan.id) }, set: { if $0 { hidden.loans.remove(loan.id) } else { hidden.loans.insert(loan.id) } })) {
                                Text(loan.name.isEmpty ? loan.provider : "\(loan.name), \(loan.provider)")
                            }
                        }
                    }
                }
            }
            Footnote("The phone's totals still count every EMI, so they match this Mac. Changes show after its next sync.").font(.callout)
        }
    }
}

struct ShowEMIsToggle: View {
    @Binding var isOn: Bool
    let detail: String

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Show EMIs on this phone").fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle("Show EMIs on this phone", isOn: $isOn).toggleStyle(.switch).labelsHidden().accessibilityHint(detail)
        }
    }
}

struct ConnectSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ViewState private var method = PairingOffer.Method.password
    @ViewState private var password = ""
    @ViewState private var again = ""
    @ViewState private var showsEMIs = true
    @ViewState private var copied: String?

    private var ready: Bool { method == .key || (password.count >= PairingOffer.minimumPassword && password == again) }
    private var problem: String? {
        if !password.isEmpty && password.count < PairingOffer.minimumPassword { return "Use at least \(PairingOffer.minimumPassword) characters." }
        return !again.isEmpty && again != password ? "The two passwords don't match." : nil
    }

    var body: some View {
        if let peer = store.justConnected {
            SheetFrame(title: "\(peer.name) is connected", width: 440, buttons: SheetButtons(confirm: "Done", cancel: nil) { dismiss() }) {
                ConnectPicture(connected: true).frame(maxWidth: .infinity).padding(.vertical, 24).background(Theme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
                Footnote("It syncs whenever MoneyJar is open and unlocked on both, on the same Wi-Fi.")
            }
        } else if let offer = store.offer {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                if offer.isOpen(at: timeline.date) { code(offer, now: timeline.date) } else { expired(offer) }
            }
        } else { choose }
    }

    private var choose: some View {
        SheetFrame(title: "Connect a phone", width: 440, buttons: SheetButtons(confirm: "Show QR code", disabled: !ready, cancel: { dismiss() }) { start() }) {
            Field(label: "Approve the phone with") {
                HStack(spacing: 10) {
                    MethodCard(symbol: "textformat.abc", title: "A password", detail: "You make one up", selected: method == .password) { method = .password }
                    MethodCard(symbol: "key", title: "A one-time key", detail: "MoneyJar makes it", selected: method == .key) { method = .key }
                }
            }
            if method == .password {
                Field(label: "Password") { TextBox(label: "Password", text: $password, prompt: "At least \(PairingOffer.minimumPassword) characters", secure: true) }
                Field(label: "Type it again", hint: problem ?? "You'll type it once on the phone. It isn't your PIN.", isError: problem != nil) {
                    TextBox(label: "Type it again", text: $again, secure: true)
                }
            } else {
                Footnote("The key shows beside the QR code. You'll type it once on the phone.")
            }
            ShowEMIsToggle(isOn: $showsEMIs, detail: "You can change this later, or pick single EMIs.")
        }
    }

    private func code(_ offer: PairingOffer, now: Date) -> some View {
        SheetFrame(title: "Scan with your phone", width: 620, buttons: SheetButtons(confirm: nil, cancel: { dismiss() }) {}) {
            HStack(alignment: .top, spacing: 28) {
                VStack(spacing: 12) {
                    Group {
                        if let link = store.link, let qr = QRCode.image(for: link.text) {
                            Image(nsImage: qr).interpolation(.none).resizable().accessibilityLabel("QR code to connect a phone")
                        } else { ProgressView() }
                    }
                    .frame(width: 230, height: 230)
                    .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line) }
                    timeLeft(offer, now: now).frame(width: 258)
                }
                VStack(alignment: .leading, spacing: 18) {
                    StepRow(1, "Open MoneyJar on your phone and go to Settings.")
                    StepRow(2, "Tap Connect to your Mac and point the camera at this code.")
                    StepRow(3) {
                        if offer.method == .key {
                            Text("Type this key on the phone.")
                            Text(offer.secret).font(.title3.weight(.semibold).monospaced()).textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.8)
                                .padding(.horizontal, 12).frame(height: 42).background(Theme.well, in: RoundedRectangle(cornerRadius: 9))
                                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line) }
                            Button(copied == offer.secret ? "Key copied" : "Copy key") { copy(offer.secret) }.buttonStyle(.textLink)
                        } else { Text("Type the password you just chose.") }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Camera not working?").foregroundStyle(.secondary)
                        Button(copied != nil && copied == store.link?.text ? "Code copied" : "Copy the code to paste on the phone") { copy(store.link?.text ?? "") }
                            .buttonStyle(.textLink).disabled(store.link == nil)
                    }
                    .font(.callout)
                }
                .padding(.top, 4)
            }
        }
    }

    private func timeLeft(_ offer: PairingOffer, now: Date) -> some View {
        let left = max(0, offer.expires.timeIntervalSince(now)), seconds = Int(left)
        return VStack(spacing: 6) {
            GeometryReader { g in
                Capsule().fill(Theme.line)
                Capsule().fill(left < 60 ? Theme.spent : Theme.accent).frame(width: g.size.width * min(1, left / PairingOffer.lifetime))
            }
            .frame(height: 4).accessibilityHidden(true)
            Text("Works once, for another \(seconds / 60):\(String(format: "%02d", seconds % 60))").font(.callout).foregroundStyle(.secondary).monospacedDigit()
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
        store.offerConnection(offer, hidesEMIs: !showsEMIs)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = text
    }
}

/// One of two ways to approve a phone.
private struct MethodCard: View {
    let symbol: String
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(selected ? Theme.accent : Color.secondary).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(selected ? Theme.accent.opacity(0.1) : hovering ? Theme.well : Theme.card, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2 : 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
