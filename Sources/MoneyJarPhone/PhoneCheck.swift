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

        phone.update { d in d.payRecurring(d.nextDue(for: d.recurring[0]), amount: 21_500_00, date: Date(), accountID: nil, reference: nil) }
        await phone.syncNow()
        check(await settled() && mac.data.nextDue(for: mac.data.recurring[0]).number == 2 && mac.data.recurring(dueInMonthOf: Date())[0].amount == 21_500_00,
              "a recurring payment paid here is paid on the Mac")
        phone.update { d in
            d.accounts.append(Account(title: "Savings", bank: "ICICI Bank"))
            d.saveTransfer(Transfer(amount: 30_000_00, fromID: d.accounts[0].id, toID: d.accounts[1].id))
        }
        await phone.syncNow()
        check(await settled() && mac.data.leftByAccount().map(\.amount) == phone.data.leftByAccount().map(\.amount)
              && mac.data.leftByAccount().first { $0.name == "Savings" }?.amount == 30_000_00, "a self transfer moves money between accounts on both")
        let leftBefore = mac.data.totalsTillNow().left
        phone.update { d in d.accounts[1].opening = 12_000_00 }
        await phone.syncNow()
        check(await settled() && mac.data.accounts[1].opening == 12_000_00 && mac.data.totalsTillNow().left == leftBefore + 12_000_00
              && mac.data.leftByAccount().first { $0.name == "Savings" }?.amount == 42_000_00, "an opening balance reaches the Mac and counts as left")
        phone.update { d in d.jars[0].bankID = d.accounts[1].id }
        await phone.syncNow()
        let toJar = mac.data.selfTransfers(inMonthOf: Date()).filter { $0.jarID == mac.data.jars[0].id }
        check(await settled() && toJar.count == 2 && toJar.allSatisfy { mac.data.route($0).contains("to Savings, for Goa") }, "changing a jar's account updates its past transfers on both")
        phone.update { d in d.incomes[0].accountingShift = 1 }
        await phone.syncNow()
        let next = Income.accountingMonth(of: Date(), shift: 1)
        check(await settled() && mac.data.incomes[0].accountingShift == 1 && mac.data.totals(inMonthOf: next).received == 2_85_000_00
              && mac.data.totals(inMonthOf: Date()).received == 0, "the accounting month reaches the Mac")
        await shoot(TransactionForm(.income(phone.data.incomes[0])), "phone-accounting-month", phone, out)
        phone.update { d in d.incomes[0].accountingShift = 0 }
        await phone.syncNow()

        let screens: [(String, AnyView)] = [
            ("overview", AnyView(OverviewScreen())), ("transactions", AnyView(TransactionsScreen())), ("jars", AnyView(JarsScreen())),
            ("jar", AnyView(NavigationStack { JarScreen(id: phone.data.jars[0].id) })), ("emis", AnyView(LoansScreen())),
            ("emi", AnyView(NavigationStack { LoanScreen(id: phone.data.loans[0].id) })), ("settings", AnyView(SettingsScreen())), ("accounts", AnyView(NavigationStack { AccountsScreen() })), ("take", AnyView(TakeForm(jar: phone.data.jars[0], available: 1_000_00))),
            ("expense", AnyView(TransactionForm(.expense(phone.data.expenses[0])))), ("put", AnyView(PutForm(jar: phone.data.jars[0]))),
            ("jar-form", AnyView(JarForm(jar: phone.data.jars[0]))), ("emi-form", AnyView(LoanForm(loan: phone.data.loans[0]))),
            ("recurring-form", AnyView(RecurringForm(item: phone.data.nextDue(for: phone.data.recurring[1])))),
            ("recurring-pay", AnyView(PayRecurringForm(item: phone.data.nextDue(for: phone.data.recurring[1])))),
            ("transfer", AnyView(TransferForm(transfer: phone.data.transfers[0]))),
            ("jar-entry", AnyView(JarEntryForm(entry: phone.data.entries[0]))),
            ("pay", AnyView(PayForm(emi: phone.data.nextEMI(for: phone.data.loans[0])!))),
        ]
        for (name, view) in screens { await shoot(view, "phone-\(name)", phone, out) }
        await shoot(OverviewScreen(), "phone-overview-dark", phone, out, dark: true)
        await shoot(OverviewScreen(), "phone-overview-full", phone, out, height: 2500)
        await shoot(AccountForm(account: phone.data.accounts[1]), "phone-account-form", phone, out)
        await shoot(NavigationStack { CategoryScreen(id: phone.data.expenses[0].categoryID, month: Date()) }, "phone-category", phone, out)

        phone.update { d in d.expenses.append({ var e = Expense(amount: 5_621_00, note: "Bike EMI"); e.emi = EMILink(loanID: d.loans[0].id, number: 4); return e }()) }
        await phone.syncNow()
        let bike = mac.data.loans[0]
        var fridge = bike
        fridge.id = UUID(); fridge.name = "Fridge"; fridge.provider = "HDFC Bank"
        mac.update { d in
            d.loans.append(fridge)
            var e = Expense(amount: 2_000_00, note: "Fridge EMI"); e.emi = EMILink(loanID: fridge.id, number: 4); d.expenses.append(e)
        }
        mac.setHiddenEMIs(.init(loans: [bike.id]), for: mac.peers[0].id)
        await phone.syncNow()
        check(await settled() && phone.shown.loans == [fridge] && phone.data.loans.count == 2
              && phone.listed(phone.data.expenses).compactMap(\.emi?.loanID) == [fridge.id], "only the chosen EMI and its payments are hidden")
        check(phone.data.totalsTillNow().left == mac.data.totalsTillNow().left, "totals match the Mac while one EMI is hidden")
        check(!phone.shown.paymentReminders().contains { $0.title == "Bike" } && phone.shown.paymentReminders().contains { $0.title == "Fridge" }, "no reminders for the hidden EMI")
        await shoot(LoansScreen(), "phone-emis-some-hidden", phone, out)
        await shoot(OverviewScreen(), "phone-overview-some-hidden", phone, out, height: 2300)
        mac.setHiddenEMIs(.init(all: true), for: mac.peers[0].id)
        await phone.syncNow()
        check(await settled() && phone.shown.loans.isEmpty && phone.data.loans == mac.data.loans && !phone.data.loans.isEmpty, "hidden EMIs still sync")
        let all = phone.data.expenses(inMonthOf: Date())
        check(phone.listed(all).count == all.count - 2 && !phone.listed(all).contains { $0.emi != nil }, "payments of hidden EMIs aren't listed")
        check(phone.data.totalsTillNow().left == mac.data.totalsTillNow().left && phone.data.totals(inMonthOf: Date()).spent == mac.data.totals(inMonthOf: Date()).spent
              && phone.data.leftByAccount().map(\.amount) == mac.data.leftByAccount().map(\.amount), "totals match the Mac while EMIs are hidden")
        for (name, view) in [("overview", AnyView(OverviewScreen())), ("transactions", AnyView(TransactionsScreen())), ("emis", AnyView(LoansScreen())), ("settings", AnyView(SettingsScreen()))] {
            await shoot(view, "phone-\(name)-hidden", phone, out, height: name == "overview" ? 2300 : 780)
        }
        let peer = phone.mac!
        phone.disconnect()
        check(phone.hiddenEMIs.all, "disconnecting doesn't show hidden EMIs")
        _ = phone.addPeer(peer)
        mac.setHiddenEMIs(.init(), for: mac.peers[0].id)
        await phone.syncNow()
        check(await settled() && phone.hiddenEMIs.isEmpty && phone.listed(all).count == all.count, "EMIs can be shown again")

        phone.lock()
        check(phone.data.jars.isEmpty, "lock clears data from memory")
        await shoot(PhoneScreens(), "phone-locked", phone, out)
        check(await phone.unlock(pin: "775533") == nil && phone.mac != nil && phone.data.jars.count == 2, "data and connection survive locking")
        check(!phone.revealed, "amounts are hidden after unlocking")
        for (name, view) in [("overview", AnyView(OverviewScreen())), ("transactions", AnyView(TransactionsScreen())), ("jar", AnyView(NavigationStack { JarScreen(id: phone.data.jars[0].id) })),
                             ("payments", AnyView(LoansScreen())), ("expense", AnyView(TransactionForm(.expense(phone.data.expenses[0])))), ("jar-form", AnyView(JarForm(jar: phone.data.jars[0]))),
                             ("pin", AnyView(RevealPINSheet(store: phone)))] { await shoot(view, "phone-masked-\(name)", phone, out, height: name == "overview" ? 2300 : 780) }
        check(await phone.reveal(pin: "111222") != nil && !phone.revealed, "a wrong PIN doesn't show amounts")
        check(await phone.reveal(pin: "775533") == nil && phone.revealed, "the right PIN shows amounts")
        phone.hide()
        check(!phone.revealed && !phone.data.jars.isEmpty, "amounts can be hidden again without locking")
        mac.removePeer(mac.peers[0].id)
        // Stops the sync line from changing between pictures.
        let samePeer = phone.mac!
        phone.disconnect()
        for (name, view) in [("Overview", AnyView(OverviewScreen())), ("Transactions", AnyView(TransactionsScreen())), ("Jars", AnyView(JarsScreen())), ("Payments", AnyView(LoansScreen())),
                             ("a jar", AnyView(NavigationStack { JarScreen(id: phone.data.jars[0].id) })), ("an EMI", AnyView(NavigationStack { LoanScreen(id: phone.data.loans[0].id) })),
                             ("Accounts", AnyView(NavigationStack { AccountsScreen() }))] {
            check(await eyeWorks(view, phone, pin: "775533"), "the eye changes every amount on \(name)")
        }
        let usual = phone.showsFor
        phone.hide()
        phone.showsFor = .milliseconds(600)
        _ = await phone.reveal(pin: "775533")
        let shownFirst = phone.revealed
        try? await Task.sleep(for: .milliseconds(1200))
        check(usual == .seconds(300) && shownFirst && !phone.revealed && Money.hidden, "amounts hide themselves after the set time")
        phone.showsFor = usual
        _ = await phone.reveal(pin: "775533")
        _ = phone.addPeer(samePeer)
        await phone.syncNow()
        check(phone.syncStatus == .failed(SyncError.notConnected.localizedDescription), "disconnecting on the Mac stops syncing")
        server.stop()
        check(true, "reached the end")
    }

    /// Hides and shows amounts on a page that's already open, and compares it with freshly opened ones.
    private static func eyeWorks<V: View>(_ view: V, _ store: PhoneStore, pin: String) async -> Bool {
        func open() -> NSWindow {
            let window = NSWindow(contentViewController: NSHostingController(rootView: view.environmentObject(store).tint(Theme.accent).frame(width: 390, height: 1400)))
            window.ignoresMouseEvents = true // macOS may keep it partly on screen, where it would catch real clicks.
            window.setFrameOrigin(.init(x: -5000, y: -5000))
            window.orderBack(nil)
            return window
        }
        func textFields(in view: NSView) -> [NSView] { view is NSTextField ? [view] : view.subviews.flatMap(textFields) }
        func picture(_ window: NSWindow) async -> Data? {
            try? await Task.sleep(for: .milliseconds(700))
            guard let content = window.contentView, let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return nil }
            content.cacheDisplay(in: content.bounds, to: rep)
            // The system changes the grey of an empty text field's prompt by itself, so text fields are left out.
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.black.setFill()
            for field in textFields(in: content) {
                var frame = field.convert(field.bounds, to: content)
                if content.isFlipped { frame.origin.y = content.bounds.height - frame.maxY }
                frame.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            return rep.tiffRepresentation
        }
        /// Gives a busy computer up to 5 seconds to redraw. A page that never updates still fails.
        func picture(_ window: NSWindow, expecting expected: Data?) async -> Data? {
            var latest = await picture(window)
            for _ in 0..<6 where latest != expected { latest = await picture(window) }
            return latest
        }
        /// The first picture of a new window, once it has stopped changing.
        func settled(_ window: NSWindow) async -> Data? {
            let first = await picture(window)
            var last = first
            for _ in 0..<6 {
                let next = await picture(window)
                if next == last { return next }
                last = next
            }
            return last
        }
        store.hide()
        let window = open()
        let hidden = await settled(window)
        _ = await store.reveal(pin: pin)
        var shown = await picture(window)
        let other = open()
        let fresh = await settled(other)
        if shown != fresh { shown = await picture(window, expecting: fresh) }
        store.hide()
        let again = await picture(window, expecting: hidden), openedShown = await picture(other, expecting: hidden)
        window.close()
        other.close()
        _ = await store.reveal(pin: pin)
        return hidden != nil && hidden != shown && shown == fresh && again == hidden && openedShown == hidden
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
        d.recurring = [Recurring(name: "Rent", amount: 22_000_00, firstDue: now, categoryID: d.categories[2].id, accountID: bank),
                       Recurring(name: "Cook", amount: 6_000_00, firstDue: now.addingTimeInterval(86_400))]
        let start = Calendar.current.date(byAdding: .month, value: -4, to: now)!
        d.loans = [Loan(name: "Bike", provider: "Bajaj Finance", principal: 1_20_000_00, rate: 1150, tenure: 24, startDate: start,
                        dueDay: Calendar.current.component(.day, from: now), paidBefore: 3, accountID: bank)]
    }

    private static func shoot<V: View>(_ view: V, _ name: String, _ store: PhoneStore, _ out: URL, dark: Bool = false, height: CGFloat = 780) async {
        let host = NSHostingController(rootView: view.environmentObject(store).tint(Theme.accent).frame(width: 390, height: height))
        let window = NSWindow(contentViewController: host)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.ignoresMouseEvents = true // macOS may keep it partly on screen, where it would catch real clicks.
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
