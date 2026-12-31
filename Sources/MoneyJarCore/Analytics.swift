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
        expenses.filter { calendar.isDate($0.date, equalTo: date, toGranularity: .month) }
    }

    public func incomes(inMonthOf date: Date, calendar: Calendar = .current) -> [Income] {
        incomes.filter { calendar.isDate($0.date, equalTo: date, toGranularity: .month) }
    }

    /// Money put into jars. Shown in Transactions as self transfers, and counted as saved, never as spent.
    public func selfTransfers(inMonthOf date: Date, calendar: Calendar = .current) -> [JarEntry] {
        entries.filter { $0.kind != .withdrawal && calendar.isDate($0.date, equalTo: date, toGranularity: .month) }
    }

    /// Everything listed in Transactions, across all months.
    public var transactionCount: Int {
        expenses.count + incomes.count + entries.filter { $0.kind != .withdrawal }.count
    }

    public func totals(inMonthOf date: Date, calendar: Calendar = .current) -> MonthTotals {
        MonthTotals(
            month: calendar.dateInterval(of: .month, for: date)?.start ?? date,
            received: incomes(inMonthOf: date, calendar: calendar).reduce(0) { $0 + $1.amount },
            spent: expenses(inMonthOf: date, calendar: calendar).reduce(0) { $0 + $1.amount },
            saved: entries.reduce(0) { calendar.isDate($1.date, equalTo: date, toGranularity: .month) ? $0 + $1.signedAmount : $0 })
    }

    /// Everything ever received and spent, and what the jars hold now. `left` is what remains outside the jars.
    public func totalsTillNow() -> (received: Paise, spent: Paise, inJars: Paise, left: Paise) {
        let received = incomes.reduce(0) { $0 + $1.amount }
        let spent = expenses.reduce(0) { $0 + $1.amount }
        let inJars = entries.reduce(0) { $0 + $1.signedAmount }
        return (received, spent, inJars, received - spent - inJars)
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
            return calendar.component(.day, from: $1.date) <= day ? $0 + $1.amount : $0
        }
    }

    public func dailyPace(inMonthOf date: Date, throughDay last: Int, calendar: Calendar = .current) -> [DayTotal] {
        guard last > 0 else { return [] }
        let byDay = Dictionary(grouping: expenses(inMonthOf: date, calendar: calendar)) { calendar.component(.day, from: $0.date) }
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
