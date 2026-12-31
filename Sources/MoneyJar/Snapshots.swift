#if DEBUG
import AppKit
import CoreImage
import MoneyJarCore
import MoneyJarUI
import SwiftUI

/// Developer check: `MONEYJAR_SNAPSHOTS=/some/folder .build/debug/MoneyJar`
/// Runs the real store against a temporary folder with sample data and saves a picture of each screen.
@MainActor
enum Snapshots {
    static func run(into out: URL) async {
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)") }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("moneyjar-\(UUID())")
        defer { try? FileManager.default.removeItem(at: home) }
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let store = AppStore(folder: home)
        check(store.phase == .setup, "first launch asks for setup")
        await shoot(RootView(), "setup", store, out)
        await store.setUp(pin: "482913", touchID: false)
        check(store.phase == .unlocked, "setup unlocks")
        await shoot(MainView(), "overview-empty", store, out)

        if AppStore.touchIDAvailable {
            store.setTouchID(true)
            check(store.touchIDEnabled && store.canUnlockWithTouchID, "Touch ID enrolment (this Mac has a sensor)")
        } else {
            print("skip Touch ID enrolment (not available on this Mac)")
        }
        store.update(fill)
        store.lock()
        check(store.phase == .locked && store.data.jars.isEmpty, "lock clears data from memory")
        await shoot(RootView(), "locked", store, out)
        check(await store.unlock(pin: "111222") != nil && store.phase == .locked, "wrong PIN refused")
        check(await store.unlock(pin: "482913") == nil && store.data.jars.count == 4, "right PIN restores data")

        for section in [AppStore.Section.overview, .analytics, .transactions, .jars, .emis, .accounts] {
            store.section = section
            await shoot(MainView(), section.rawValue.lowercased(), store, out, size: .init(width: 1200, height: section == .analytics ? 1330 : 860))
        }
        store.section = .overview
        await shoot(MainView(), "overview-dark", store, out, dark: true)
        store.section = .analytics
        await shoot(MainView(), "analytics-dark", store, out, dark: true)
        await shoot(MainView().defaultScrollAnchor(.bottom), "analytics-end", store, out)
        await shoot(MainView().defaultScrollAnchor(.bottom), "analytics-end-dark", store, out, dark: true)
        let jar = store.data.jars[0]
        store.openJar(jar.id)
        await shoot(MainView(), "jar-detail", store, out)
        store.openJarID = nil
        await shoot(PutMoneySheet(jar: jar), "put-money", store, out, size: nil)
        await shoot(PutMoneySheet(jar: jar, startAtQR: true), "put-money-qr", store, out, size: nil)
        await shoot(PutMoneySheet(jar: store.data.jars[2]), "put-money-no-upi", store, out, size: nil)
        await shoot(JarEditor(jar: jar), "jar-editor", store, out, size: nil)
        await shoot(AccountEditor(account: store.data.accounts[0]), "account-editor", store, out, size: nil)
        await shoot(TransactionEditor(.expense(store.data.expenses[0])), "expense-editor", store, out, size: nil)
        await shoot(TransactionEditor(.new(.income)), "income-editor", store, out, size: nil)
        let loans = store.data.loans
        store.openLoan(loans[0].id)
        await shoot(MainView(), "loan-detail", store, out, size: .init(width: 1200, height: 1000))
        store.openLoan(loans[1].id)
        await shoot(MainView(), "loan-detail-dark", store, out, dark: true)
        store.openLoanID = nil
        await shoot(LoanEditor(loan: loans[1]), "loan-editor", store, out, size: nil)
        // Pictures leave out the text of pop-up menus, so read it from the controls.
        let firstDue = loans[1].dueDate(1).formatted(.dateTime.day().month().year())
        check(menuTitles == ["Day \(loans[1].dueDay)", firstDue], "EMI menus show \(menuTitles)")
        await shoot(LoanEditor(loan: nil), "loan-editor-new", store, out, size: nil)
        let due = store.data.nextEMI(for: loans[1])!
        await shoot(PayEMISheet(emi: due), "pay-emi", store, out, size: nil)
        let count = store.data.expenses.count
        store.update { $0.payEMI(due, amount: due.instalment.amount, date: Date(), accountID: due.loan.accountID, reference: "7731") }
        store.lock()
        _ = await store.unlock(pin: "482913")
        check(store.data.expenses.count == count + 1 && store.data.nextEMI(for: loans[1])?.instalment.number == due.instalment.number + 1,
              "paid EMI is in transactions after unlocking again")
        check(store.data.expenses.last.map { store.data.categoryName($0.categoryID) } == "EMI", "paid EMI is spent under the EMI category")
        store.section = .transactions
        store.filter.kind = .transfer
        await shoot(MainView(), "self-transfers", store, out)
        store.filter = .init()
        store.section = .settings
        await shoot(MainView(), "settings", store, out)
        await checkSync(store, out, check)
        store.section = .backup
        await shoot(MainView(), "backup-new", store, out)

        await store.setBackupPassphrase("river lamp cactus nine")
        await shoot(MainView(), "backup", store, out)
        let file = home.appendingPathComponent("drive/test.jarbackup")
        check(store.writeBackup(to: file), "backup written and verified")
        let before = store.data
        store.update { $0.deleteJar(jar.id); $0.deleteLoan(loans[0].id) }
        do {
            let backup = try BackupFile.read(Data(contentsOf: file))
            await shoot(RestoreSheet(file: backup), "restore", store, out, size: nil)
            let opened = try backup.open(with: .passphrase("river lamp cactus nine"))
            await shoot(RestoreSheet(file: backup, opened: opened), "restore-unlocked", store, out, size: nil)
            check(store.restore(opened.data, keys: opened.keys) && store.data == before && store.data.loans.count == 3, "restore brings the deleted jar and EMI back")
            check(store.canUndoRestore, "restore can be undone")
            store.undoRestore()
            check(store.data.jars.count == 3 && !store.canUndoRestore, "undo returns to the earlier data")
        } catch { check(false, "restore: \(error)") }

        let link = UPI.link(id: jar.upiID!, payee: jar.payeeName!, amount: 5_000_00, note: jar.name)
        if let tiff = QRCode.image(for: link)?.tiffRepresentation, let image = CIImage(data: tiff) {
            let padded = image.composited(over: CIImage(color: .white).cropped(to: image.extent.insetBy(dx: -60, dy: -60)))
            let found = CIDetector(ofType: CIDetectorTypeQRCode, context: nil)?.features(in: padded).first as? CIQRCodeFeature
            check(found?.messageString == link, "QR decodes to \(link)")
        } else { check(false, "QR image") }
        check(true, "reached the end")
    }

    /// Acts as an iPhone against the real Mac store, over the network.
    private static func checkSync(_ store: AppStore, _ out: URL, _ check: (Bool, String) -> Void) async {
        store.section = .sync
        await shoot(MainView(), "iphone-new", store, out)
        await shoot(ConnectSheet(), "connect", store, out, size: nil)
        store.offerConnection(.key())
        for _ in 0..<50 where store.link == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let link = store.link, let offer = store.offer else { return check(false, "QR code is ready to scan") }
        check(true, "QR code is ready to scan")
        await shoot(ConnectSheet(), "connect-code", store, out, size: nil)
        var phone = SyncSnapshot(data: .starter())
        phone.data.expenses = [Expense(amount: 777_00, categoryID: phone.data.categories[0].id, note: "Added on the iPhone")]
        let device = UUID()
        do {
            let peer = try await SyncClient.pair(link, secret: offer.secret, device: device, deviceName: "Test iPhone")
            check(store.peers.count == 1 && store.offer == nil, "iPhone connects with the key")
            await shoot(ConnectSheet(), "connected", store, out, size: nil)
            let before = store.data
            phone = try await SyncClient.sync(phone, with: peer, device: device) ?? phone
            check(phone.data.jars == before.jars && phone.data.loans == before.loans && phone.data.expenses.count == before.expenses.count + 1, "iPhone gets the Mac's data")
            check(store.data.expenses.contains { $0.note == "Added on the iPhone" && store.data.categoryName($0.categoryID) == "Groceries" }
                && store.data.categories.count == before.categories.count, "Mac gets the iPhone's data without doubling categories")
            store.lock()
            var refused = false
            do { _ = try await SyncClient.sync(phone, with: peer, device: device) } catch { refused = true }
            check(refused, "locked Mac doesn't answer")
            _ = await store.unlock(pin: "482913")
            try? await Task.sleep(for: .milliseconds(500))
            check(store.peers.count == 1 && store.snapshot.digest == phone.digest, "connection and data survive locking")
            store.section = .sync
            await shoot(MainView(), "iphone", store, out)
            store.disconnect(store.peers[0])
        } catch { check(false, "sync: \(error)") }
    }

    private static func fill(_ d: inout AppData) {
        func ago(_ months: Int, _ days: Int = 0) -> Date {
            let c = Calendar.current
            return c.date(byAdding: .day, value: -days, to: c.date(byAdding: .month, value: -months, to: Date())!)!
        }
        d.jars = [Jar(name: "Goa trip", goal: 60_000_00, monthly: 5_000_00, upiID: "sample@okaxis", payeeName: "Sample Person", color: "marigold"),
                  Jar(name: "Emergency fund", goal: 3_00_000_00, monthly: 10_000_00, color: "pine"),
                  Jar(name: "New laptop", goal: 1_20_000_00, color: "sky"),
                  Jar(name: "Diwali gifts", goal: 15_000_00, monthly: 2_500_00, color: "brick")]
        for m in 0..<5 { d.entries.append(JarEntry(jarID: d.jars[0].id, amount: 5_000_00, kind: .monthly, date: ago(m), reference: "48\(m)1")) }
        d.entries.append(JarEntry(jarID: d.jars[0].id, amount: 8_000_00, kind: .custom, date: ago(2, 4), reference: "99A2", note: "Bonus"))
        d.entries.append(JarEntry(jarID: d.jars[0].id, amount: 1_500_00, kind: .withdrawal, date: ago(1, 3), note: "Train tickets"))
        d.entries.append(JarEntry(jarID: d.jars[1].id, amount: 1_84_000_00, kind: .custom, date: ago(1)))
        d.entries.append(JarEntry(jarID: d.jars[2].id, amount: 12_499_50, kind: .custom, date: ago(1)))
        d.entries.append(JarEntry(jarID: d.jars[3].id, amount: 15_000_00, kind: .custom, date: ago(0)))
        d.accounts = [Account(title: "Salary account", bank: "HDFC Bank", last4: "4821"), Account(title: "Savings", bank: "ICICI Bank", last4: "0937"),
                      Account(title: "Wallet cash", bank: "Cash")]
        let ids = d.accounts.map(\.id)
        for i in d.entries.indices where d.entries[i].kind != .withdrawal { d.entries[i].accountID = ids[i % 2] }
        d.jars[0].accountID = ids[0]
        for m in 0..<6 {
            let start = Calendar.current.dateInterval(of: .month, for: ago(m))!.start
            func on(_ day: Int) -> Date { start.addingTimeInterval(Double(day - 1) * 86400 + 36000) }
            d.incomes.append(Income(amount: 85_000_00, date: on(1), sourceID: d.incomeSources[0].id, accountID: ids[0], reference: "55\(m)8"))
            if m % 2 == 0 { d.incomes.append(Income(amount: 12_000_00, date: on(9), sourceID: d.incomeSources[1].id, accountID: ids[1], note: "Website project")) }
            let rows: [(Int, Int, Int, String, Int)] = [
                (2, 22_000_00, 2, "", 0), (4, 3_240_00 + m * 210_00, 0, "Monthly rations", 0), (7, 1_846_50, 3, "Electricity", 1),
                (11, 1_420_00 + m * 90_00, 0, "Vegetables and fruit", 2), (12, 2_899_00 * (m % 3 + 1) / 2, 1, "Clothes", 1), (15, 999_00, 3, "Internet", 0),
                (18, 640_00 + m * 330_00, 5, "Dinner with friends", 2), (21, m == 1 ? 9_800_00 : 1_150_00, 4, "Train tickets", 1), (24, 760_00, 6, "Medicines", 2)]
            for r in rows {
                d.expenses.append(Expense(amount: r.1, date: on(r.0), categoryID: d.categories[r.2].id, accountID: ids[r.4],
                                          reference: r.4 == 2 ? nil : "7\(m)\(r.0 % 10)4", note: r.3))
            }
        }
        d.expenses.removeAll { $0.date > Date() }
        let day = { (n: Int) in Calendar.current.component(.day, from: Calendar.current.date(byAdding: .day, value: n, to: Date())!) }
        var home = Loan(name: "Home loan", provider: "HDFC Bank", principal: 25_00_000_00, rate: 850, tenure: 240, startDate: ago(20), dueDay: day(-6), accountID: ids[0])
        var bike = Loan(name: "Bike", provider: "Bajaj Finance", principal: 1_20_000_00, rate: 1150, tenure: 24, startDate: ago(9), dueDay: day(2), accountID: ids[1])
        var phone = Loan(provider: "Amazon Pay", principal: 42_000_00, rate: 0, tenure: 6, startDate: ago(4), dueDay: day(-2))
        func past(_ l: Loan) -> Int { l.schedule().filter { $0.due < Calendar.current.startOfDay(for: Date()) }.count }
        home.paidBefore = past(home) - 1; bike.paidBefore = past(bike); phone.paidBefore = past(phone) - 1
        d.loans = [home, bike, phone]
        d.payEMI(d.nextEMI(for: home)!, amount: home.emi, date: ago(0, 6), accountID: ids[0], reference: "3390")
        d.incomes.removeAll { $0.date > Date() }
    }

    private static var menuTitles: [String] = []

    private static func popUps(in view: NSView) -> [NSPopUpButton] {
        (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(popUps)
    }

    private static func shoot<V: View>(_ view: V, _ name: String, _ store: AppStore, _ out: URL,
                                       size: CGSize? = .init(width: 1040, height: 700), dark: Bool = false) async {
        let host = NSHostingController(rootView: view.environmentObject(store).tint(Theme.accent))
        let window = NSWindow(contentViewController: host)
        if size != nil { window.styleMask.insert(.fullSizeContentView); window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.setContentSize(size ?? host.view.fittingSize)
        window.setFrameOrigin(.init(x: -5000, y: -5000))
        window.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(900))
        if let frame = window.contentView?.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
        }
        menuTitles = popUps(in: host.view).map { $0.titleOfSelectedItem ?? "" }
        window.close()
    }
}
#endif
