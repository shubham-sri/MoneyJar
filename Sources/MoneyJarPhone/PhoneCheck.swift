#if DEBUG && os(macOS)
import AppKit
import MoneyJarCore
import MoneyJarUI
import SwiftUI

/// Developer check: runs the iPhone app's real store and screens on a Mac, syncing with a real server over the network.
/// The pictures use Mac controls, so they show content and layout, not the exact look on an iPhone.
@MainActor
public enum PhoneCheck {
    public static func run(into out: URL) async {
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok   phone: \(what)" : "FAIL phone: \(what)") }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("moneyjar-phone-\(UUID())")
        defer { try? FileManager.default.removeItem(at: home) }
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let mac = VaultStore(folder: home.appendingPathComponent("mac"))
        await mac.setUp(pin: "482913", touchID: false)
        mac.update(fill)
        let server = SyncServer(macName: "Test Mac", preferredPort: 0, host: .init(
            state: { mac.contents.sync! }, snapshot: { mac.snapshot }, connected: mac.addPeer, merged: mac.saveSynced, checked: { _ in }, offerChanged: {}))
        server.start()

        let phone = PhoneStore(folder: home.appendingPathComponent("phone"))
        check(phone.phase == .setup, "first launch asks for a PIN")
        await shoot(PhoneScreens(), "phone-setup", phone, out)
        await phone.setUp(pin: "775533", touchID: false)
        await shoot(OverviewScreen(), "phone-overview-empty", phone, out)
        phone.update { d in d.expenses.append(Expense(amount: 120_00, categoryID: d.categories[0].id, note: "Tea on the phone")) }

        server.begin(.password("correct horse")!)
        for _ in 0..<50 where server.link == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let link = server.link, let same = try? PairingLink(link.text) else { return check(false, "connection code") }
        check(same == link, "scanned text gives the same code")
        await shoot(ConnectScreen(), "phone-connect", phone, out)
        await shoot(ConnectScreen(link: link), "phone-password", phone, out)
        let wrong = await phone.connect(link, secret: "wrong horse")
        check(wrong == "That didn't match. 4 tries left." && phone.mac == nil, "wrong password refused: \(wrong ?? "")")
        check(await phone.connect(link, secret: "correct horse") == nil && phone.mac?.name == "Test Mac", "right password connects")
        func settled() async -> Bool {
            for _ in 0..<60 {
                if mac.snapshot.digest == phone.snapshot.digest, case .synced = phone.syncStatus { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return false
        }
        check(await settled(), "both match after connecting")
        check(phone.data.jars.count == 2 && mac.data.expenses.contains { $0.note == "Tea on the phone" } && phone.data.categories.count == 7, "each has the other's data")

        phone.update { d in d.entries.append(JarEntry(jarID: d.jars[0].id, amount: 2_000_00, kind: .custom, note: "From the phone")) }
        try? await Task.sleep(for: .milliseconds(1300))
        check(await settled() && mac.data.entries.contains { $0.note == "From the phone" }, "a change here reaches the Mac by itself")
        mac.update { d in d.jars[0].name = "Goa in March"; d.expenses.removeAll { $0.note == "Tea on the phone" } }
        await phone.syncNow()
        check(phone.data.jars[0].name == "Goa in March" && !phone.data.expenses.contains { $0.note == "Tea on the phone" }, "edits and deletions on the Mac arrive here")

        let screens: [(String, AnyView)] = [
            ("overview", AnyView(OverviewScreen())), ("transactions", AnyView(TransactionsScreen())), ("jars", AnyView(JarsScreen())),
            ("jar", AnyView(NavigationStack { JarScreen(id: phone.data.jars[0].id) })), ("emis", AnyView(LoansScreen())),
            ("emi", AnyView(NavigationStack { LoanScreen(id: phone.data.loans[0].id) })), ("settings", AnyView(SettingsScreen())),
            ("expense", AnyView(TransactionForm(.expense(phone.data.expenses[0])))), ("put", AnyView(PutForm(jar: phone.data.jars[0]))),
            ("jar-form", AnyView(JarForm(jar: phone.data.jars[0]))), ("emi-form", AnyView(LoanForm(loan: phone.data.loans[0]))),
            ("pay", AnyView(PayForm(emi: phone.data.nextEMI(for: phone.data.loans[0])!))),
        ]
        for (name, view) in screens { await shoot(view, "phone-\(name)", phone, out) }
        await shoot(OverviewScreen(), "phone-overview-dark", phone, out, dark: true)

        phone.lock()
        check(phone.data.jars.isEmpty, "lock clears data from memory")
        await shoot(PhoneScreens(), "phone-locked", phone, out)
        check(await phone.unlock(pin: "775533") == nil && phone.mac != nil && phone.data.jars.count == 2, "data and connection survive locking")
        mac.removePeer(mac.peers[0].id)
        await phone.syncNow()
        check(phone.syncStatus == .failed(SyncError.notConnected.localizedDescription), "disconnecting on the Mac stops syncing")
        server.stop()
        check(true, "reached the end")
    }

    private static func fill(_ d: inout AppData) {
        let now = Date(), day = { (n: Double) in now.addingTimeInterval(-n * 60) }
        d.accounts = [Account(title: "Salary account", bank: "HDFC Bank", last4: "4821")]
        let bank = d.accounts[0].id
        d.jars = [Jar(name: "Goa trip", goal: 60_000_00, monthly: 5_000_00, upiID: "sample@okaxis", payeeName: "Sample Person", color: "marigold"),
                  Jar(name: "Emergency fund", goal: 3_00_000_00, color: "sky")]
        d.entries = [JarEntry(jarID: d.jars[0].id, amount: 25_000_00, kind: .custom, date: day(3), accountID: bank, reference: "48A1"),
                     JarEntry(jarID: d.jars[1].id, amount: 1_84_000_00, kind: .custom, date: day(4))]
        d.incomes = [Income(amount: 2_85_000_00, date: day(9), sourceID: d.incomeSources[0].id, accountID: bank, reference: "5508")]
        for (i, row) in [(3_240_00, 0, "Monthly rations"), (22_000_00, 2, ""), (1_846_50, 3, "Electricity"), (1_150_00, 4, "Train tickets")].enumerated() {
            d.expenses.append(Expense(amount: row.0, date: day(Double(i)), categoryID: d.categories[row.1].id, accountID: bank, note: row.2))
        }
        let start = Calendar.current.date(byAdding: .month, value: -4, to: now)!
        d.loans = [Loan(name: "Bike", provider: "Bajaj Finance", principal: 1_20_000_00, rate: 1150, tenure: 24, startDate: start,
                        dueDay: Calendar.current.component(.day, from: now), paidBefore: 3, accountID: bank)]
    }

    private static func shoot<V: View>(_ view: V, _ name: String, _ store: PhoneStore, _ out: URL, dark: Bool = false) async {
        let host = NSHostingController(rootView: view.environmentObject(store).tint(Theme.accent).frame(width: 390, height: 780))
        let window = NSWindow(contentViewController: host)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.setFrameOrigin(.init(x: -5000, y: -5000))
        window.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(600))
        if let frame = window.contentView?.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
        }
        window.close()
    }
}
#endif
