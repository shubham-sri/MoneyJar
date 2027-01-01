import Foundation

public struct MonthTotals: Identifiable, Equatable {
    public let month: Date
    public let received: Paise
    public let spent: Paise
    /// Put into jars, less anything taken out.
    public let saved: Paise
    public var id: Date { month }
    public var left: Paise { received - spent - saved }
    public var isEmpty: Bool { received == 0 && spent == 0 && saved == 0 }
}

public struct AmountByName: Identifiable, Equatable {
    /// nil stands for "no category" or "no account".
    public let id: UUID?
    public let name: String
    public let amount: Paise
}

public struct CategoryRow: Identifiable, Equatable {
    public let id: UUID?
    public let name: String
    /// One amount per month, oldest first.
    public let amounts: [Paise]
    public var total: Paise { amounts.reduce(0, +) }
}

public struct DayTotal: Identifiable, Equatable {
    public let day: Int
    public let total: Paise
    public var id: Int { day }
}

extension AppData {
    public func expenses(inMonthOf date: Date, calendar: Calendar = .current) -> [Expense] {
        expenses.filter { $0.counts(inMonthOf: date, calendar: calendar) }
    }

    public func incomes(inMonthOf date: Date, calendar: Calendar = .current) -> [Income] {
        incomes.filter { $0.counts(inMonthOf: date, calendar: calendar) }
    }

    /// The last month worth showing: this one, or the next if something already counts there.
    public func lastMonth(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        let next = Expense.accountingMonth(of: now, shift: 1, calendar: calendar)
        let used = !expenses(inMonthOf: next, calendar: calendar).isEmpty || !incomes(inMonthOf: next, calendar: calendar).isEmpty
        return used ? next : now
    }

    /// Money put into jars. Shown in Transactions as self transfers, and counted as saved, never as spent.
    public func selfTransfers(inMonthOf date: Date, calendar: Calendar = .current) -> [JarEntry] {
        entries.filter { $0.kind != .withdrawal && calendar.isDate($0.date, equalTo: date, toGranularity: .month) }
    }

    /// Everything listed in Transactions, across all months.
    public var transactionCount: Int {
        expenses.count + incomes.count + entries.filter { $0.kind != .withdrawal }.count + transfers.count
    }

    /// Money moved between the user's own accounts. Changes what's left in each, but no total.
    public func accountTransfers(inMonthOf date: Date, calendar: Calendar = .current) -> [Transfer] {
        transfers.filter { calendar.isDate($0.date, equalTo: date, toGranularity: .month) }
    }

    /// Money put in a jar: "from Salary account to Savings, for Goa trip", or "from Salary account to Goa trip" when the jar has no account.
    public func route(_ entry: JarEntry) -> String {
        let jar = jars.first { $0.id == entry.jarID }
        let name = jar?.name ?? "a jar"
        let to = account(jar?.bankID).map { "to \($0.title), for \(name)" } ?? "to \(name)"
        return [account(entry.accountID).map { "from \($0.title)" }, to].compactMap { $0 }.joined(separator: " ")
    }

    /// What the jars kept in this account hold, which is part of its amount in `leftByAccount`.
    public func inJars(keptIn account: UUID?) -> Paise {
        guard let account else { return 0 }
        return jars.reduce(0) { $1.bankID == account ? $0 + saved(in: $1.id) : $0 }
    }

    /// "from Salary account to Savings"
    public func route(_ transfer: Transfer) -> String {
        "from \(account(transfer.fromID)?.title ?? "a deleted account") to \(account(transfer.toID)?.title ?? "a deleted account")"
    }

    public func totals(inMonthOf date: Date, calendar: Calendar = .current) -> MonthTotals {
        MonthTotals(
            month: calendar.dateInterval(of: .month, for: date)?.start ?? date,
            received: incomes(inMonthOf: date, calendar: calendar).reduce(0) { $0 + $1.amount },
            spent: expenses(inMonthOf: date, calendar: calendar).reduce(0) { $0 + $1.amount },
            saved: entries.reduce(0) { calendar.isDate($1.date, equalTo: date, toGranularity: .month) ? $0 + $1.signedAmount : $0 })
    }

    /// What the accounts started with, everything ever received and spent, and what the jars hold now. `left` is what remains outside the jars.
    public func totalsTillNow() -> (opening: Paise, received: Paise, spent: Paise, inJars: Paise, left: Paise) {
        let opening = accounts.reduce(0) { $0 + ($1.opening ?? 0) }
        let received = incomes.reduce(0) { $0 + $1.amount }
        let spent = expenses.reduce(0) { $0 + $1.amount }
        let inJars = entries.reduce(0) { $0 + $1.signedAmount }
        return (opening, received, spent, inJars, opening + received - spent - inJars)
    }

    /// What's in each account from everything recorded: its opening balance and what it received, less spent and put in jars, plus anything taken back out.
    /// Transfers between accounts move from one to the other, and a jar's money counts in the account the jar is kept in.
    /// Records without an account come last, so the list adds up to `totalsTillNow().left` plus the jars kept in an account.
    public func leftByAccount() -> [AmountByName] {
        let known = Set(accounts.map(\.id))
        var left: [UUID?: Paise] = [:]
        func add(_ amount: Paise, _ id: UUID?) { left[id.flatMap { known.contains($0) ? $0 : nil }, default: 0] += amount }
        for a in accounts { add(a.opening ?? 0, a.id) }
        for i in incomes { add(i.amount, i.accountID) }
        for e in expenses { add(-e.amount, e.accountID) }
        for t in entries { add(-t.signedAmount, t.accountID) }
        for t in transfers { add(-t.amount, t.fromID); add(t.amount, t.toID) }
        for jar in jars where jar.bankID.map(known.contains) == true { add(saved(in: jar.id), jar.bankID) }
        let list = accounts.map { AmountByName(id: $0.id, name: $0.title, amount: left[$0.id] ?? 0) }
        let other = left[UUID?.none] ?? 0
        return other == 0 ? list : list + [AmountByName(id: nil, name: "No account set", amount: other)]
    }

    /// Months ending with the given one, oldest first.
    public static func months(count: Int, endingAt date: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? date
        return (0..<count).reversed().compactMap { calendar.date(byAdding: .month, value: -$0, to: start) }
    }

    public func monthlyTotals(count: Int, endingAt date: Date, calendar: Calendar = .current) -> [MonthTotals] {
        Self.months(count: count, endingAt: date, calendar: calendar).map { totals(inMonthOf: $0, calendar: calendar) }
    }

    /// All the given months added together.
    public static func cumulative(_ totals: [MonthTotals]) -> (received: Paise, spent: Paise, saved: Paise) {
        totals.reduce((0, 0, 0)) { ($0.0 + $1.received, $0.1 + $1.spent, $0.2 + $1.saved) }
    }

    /// Spending up to and including a day of the month, for fair comparisons with a month still in progress.
    public func spent(inMonthOf date: Date, throughDay day: Int, category: UUID?? = nil, calendar: Calendar = .current) -> Paise {
        expenses(inMonthOf: date, calendar: calendar).reduce(0) {
            if let category, $1.categoryID != category { return $0 }
            return $1.accountingDay(calendar: calendar) <= day ? $0 + $1.amount : $0
        }
    }

    public func dailyPace(inMonthOf date: Date, throughDay last: Int, calendar: Calendar = .current) -> [DayTotal] {
        guard last > 0 else { return [] }
        let byDay = Dictionary(grouping: expenses(inMonthOf: date, calendar: calendar)) { $0.accountingDay(calendar: calendar) }
        var running = 0
        return (1...last).map { day in
            running += byDay[day, default: []].reduce(0) { $0 + $1.amount }
            return DayTotal(day: day, total: running)
        }
    }

    public func categoryName(_ id: UUID?) -> String { categories.first { $0.id == id }?.name ?? "Uncategorised" }
    public func sourceName(_ id: UUID?) -> String { incomeSources.first { $0.id == id }?.name ?? "Other income" }
    public func account(_ id: UUID?) -> Account? { accounts.first { $0.id == id } }

    public func spendingByCategory(inMonthOf date: Date, calendar: Calendar = .current) -> [AmountByName] {
        rank(expenses(inMonthOf: date, calendar: calendar), by: \.categoryID, name: categoryName)
    }

    public func spendingByAccount(count: Int, endingAt date: Date, calendar: Calendar = .current) -> [AmountByName] {
        let list = Self.months(count: count, endingAt: date, calendar: calendar).flatMap { expenses(inMonthOf: $0, calendar: calendar) }
        return rank(list, by: \.accountID) { account($0)?.title ?? "No account set" }
    }

    private func rank(_ list: [Expense], by key: KeyPath<Expense, UUID?>, name: (UUID?) -> String) -> [AmountByName] {
        Dictionary(grouping: list) { $0[keyPath: key] }
            .map { AmountByName(id: $0.key, name: name($0.key), amount: $0.value.reduce(0) { $0 + $1.amount }) }
            .sorted { ($0.amount, $1.name) > ($1.amount, $0.name) }
    }

    /// Spending per category per month, biggest category first.
    public func categoryGrid(count: Int, endingAt date: Date, calendar: Calendar = .current) -> [CategoryRow] {
        let months = Self.months(count: count, endingAt: date, calendar: calendar)
            .map { Dictionary(grouping: expenses(inMonthOf: $0, calendar: calendar), by: \.categoryID) }
        return Set(months.flatMap(\.keys)).map { id in
            CategoryRow(id: id, name: categoryName(id), amounts: months.map { ($0[id] ?? []).reduce(0) { $0 + $1.amount } })
        }
        .sorted { ($0.total, $1.name) > ($1.total, $0.name) }
    }
}
