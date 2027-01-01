// The Mac's side of scripts/check-android.sh: real syncing code and made-up records, for the Android app's tests to connect to.
#if os(macOS)
import Foundation
import MoneyJarCore

@MainActor
final class TestMac {
    var state = SyncState()
    var snapshot: SyncSnapshot
    var server: SyncServer!

    init(_ data: AppData) {
        snapshot = SyncSnapshot(data: AppData())
        snapshot.apply(data)
        server = SyncServer(macName: "Test Mac & more", preferredPort: 0, host: .init(
            state: { self.state }, snapshot: { self.snapshot },
            connected: { peer in
                self.state.add(peer)
                self.state.peers[0].hiddenEMIs = HiddenEMIs(loans: [data.loans[1].id])
                return true
            },
            merged: { next, _ in self.snapshot = next; return true }, checked: { _ in }, offerChanged: {}))
    }
}

func records(now: Date) -> AppData {
    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400 + 0.123456) }
    var d = AppData.starter()
    d.accounts = [Account(title: "Salary / main", bank: "HDFC Bank", last4: "4821", opening: 12_345_67), Account(title: "Savings", bank: "Axis Bank")]
    var goa = Jar(name: "Goa \"café\" 🏖", goal: 50_000_00, monthly: 5_000_00, upiID: "goa@okaxis", payeeName: "Asha")
    goa.accountID = d.accounts[0].id
    goa.bankID = d.accounts[1].id
    d.jars = [goa, Jar(name: "Laptop", goal: 90_000_00, color: "sky")]
    d.entries = [JarEntry(jarID: goa.id, amount: 5_000_00, kind: .monthly, date: ago(40), accountID: d.accounts[0].id, reference: "12AB"),
                 JarEntry(jarID: goa.id, amount: 1_500_50, kind: .custom, date: ago(2)), JarEntry(jarID: goa.id, amount: 700_00, kind: .withdrawal, date: ago(1), note: "Tickets")]
    for i in 0..<60 {
        var e = Expense(amount: 99_00 + i * 1_234, date: ago(Double(i) * 1.7), categoryID: i % 5 == 0 ? nil : d.categories[i % 7].id, accountID: i % 3 == 0 ? nil : d.accounts[i % 2].id, note: i % 4 == 0 ? "किराना \(i)" : "")
        if i % 9 == 0 { e.accountingShift = i % 2 == 0 ? 1 : -1 }
        d.expenses.append(e)
    }
    for i in 0..<4 { d.incomes.append(Income(amount: 80_000_00, date: ago(Double(i) * 30), sourceID: d.incomeSources[0].id, accountID: d.accounts[0].id)) }
    d.transfers = [Transfer(amount: 2_000_00, date: ago(5), fromID: d.accounts[0].id, toID: d.accounts[1].id, note: "Top up")]
    d.loans = [Loan(name: "Phone", provider: "Bajaj", principal: 60_000_00, rate: 1399, tenure: 18, startDate: ago(100), dueDay: 31, paidBefore: 1, accountID: d.accounts[0].id),
               Loan(provider: "SBI", principal: 25_00_000_00, rate: 865, tenure: 240, startDate: ago(400), dueDay: 5, firstOffset: 2, customEMI: 22_500_00, paidBefore: 9)]
    d.recurring = [Recurring(name: "Rent", amount: 28_000_00, firstDue: ago(65), categoryID: d.categories[2].id),
                   Recurring(name: "Milk", amount: 450_00, every: .week, firstDue: ago(20), remindDays: nil), Recurring(name: "Insurance", amount: 11_111_11, every: .halfYear, firstDue: ago(-9), remindDays: 7)]
    d.payRecurring(d.nextDue(for: d.recurring[0]), amount: 27_500_00, date: ago(64), accountID: nil, reference: nil)
    d.skipRecurring(d.nextDue(for: d.recurring[1]))
    d.payEMI(d.nextEMI(for: d.loans[0])!, amount: 3_700_00, date: ago(30), accountID: nil, reference: "99ZZ")
    return d
}

/// What both apps should work out from the same records. MacTest.kt makes the same lines.
func figures(_ d: AppData, now: Date) -> [String] {
    let calendar = Calendar.current, day = DateFormatter(), month = DateFormatter()
    for f in [day, month] { f.locale = Locale(identifier: "en_US_POSIX") }
    day.dateFormat = "yyyy-MM-dd"
    month.dateFormat = "yyyy-MM"
    func text(_ value: Any?) -> String { value.map { "\($0)" } ?? "null" }
    let t = d.totalsTillNow()
    var list = ["till now \(t.opening) \(t.received) \(t.spent) \(t.inJars) \(t.left)"]
    list += d.leftByAccount().map { "left \($0.name) \($0.amount) \(d.inJars(keptIn: $0.id))" }
    for back in 0...3 {
        let date = calendar.date(byAdding: .month, value: -back, to: now)!
        let m = d.totals(inMonthOf: date)
        list.append("month \(m.received) \(m.spent) \(m.saved)")
        list += d.spendingByCategory(inMonthOf: date).map { "category \($0.name) \($0.amount)" }
        list.append("pace " + d.dailyPace(inMonthOf: date, throughDay: 31).map { "\($0.total)" }.joined(separator: " "))
        list += d.emis(dueInMonthOf: date).map { "emi \($0.id) \(day.string(from: $0.due)) \($0.instalment.principal) \($0.instalment.interest) \($0.isPaid)" }
        list += d.recurring(dueInMonthOf: date).map { "recurring \($0.id) \(day.string(from: $0.due)) \($0.amount) \($0.isPaid)" }
    }
    list += d.loans.map { "loan \($0.title) \($0.calculatedEMI) \(d.outstanding(for: $0)) \(text(d.nextEMI(for: $0)?.instalment.number))" }
    list += d.jars.map { "jar \(d.saved(in: $0.id)) \(text(d.projectedFinish(for: $0, from: now).map(month.string)))" }
    list += d.emisNeedingAttention(at: now).map { "late \($0.id)" }
    list += d.recurringNeedingAttention(at: now).map { "late \($0.id)" }
    list += d.paymentReminders(after: now).map { "remind \($0.id) \(Int($0.fireDate.timeIntervalSince1970 * 1000)) \($0.amount) \($0.isEMI)" }
    return list
}

Task { @MainActor in
    let now = Date(), data = records(now: now), mac = TestMac(data), offer = PairingOffer.key()
    mac.server.start()
    mac.server.begin(offer)
    while mac.server.link == nil { try? await Task.sleep(for: .milliseconds(50)) }
    print("LINK \(mac.server.link!.text)\nSECRET \(offer.secret)\nNOW \(now.timeIntervalSinceReferenceDate)")
    figures(data, now: now).forEach { print("FIGURE \($0)") }
    print("READY")
    fflush(stdout)
    // Long enough for a build before the tests connect.
    try? await Task.sleep(for: .seconds(280))
    exit(0)
}
RunLoop.main.run()
#endif
