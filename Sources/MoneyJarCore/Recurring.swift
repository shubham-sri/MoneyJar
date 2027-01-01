import Foundation

/// A payment that comes back, such as rent or a subscription. Each time it's paid, an expense is added.
public struct Recurring: Codable, Identifiable, Hashable {
    public enum Every: String, Codable, CaseIterable, Identifiable {
        case week, month, quarter, halfYear, year
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .week: "Every week"
            case .month: "Every month"
            case .quarter: "Every 3 months"
            case .halfYear: "Every 6 months"
            case .year: "Every year"
            }
        }
        var months: Int {
            switch self { case .week: 0; case .month: 1; case .quarter: 3; case .halfYear: 6; case .year: 12 }
        }
    }

    public var id = UUID()
    public var name: String
    /// The usual amount. It can be changed each time it's paid.
    public var amount: Paise
    public private(set) var every: Every
    /// When payment `firstNumber` is due. Later ones are counted from here, so the 31st stays the 31st after a short month.
    public private(set) var firstDue: Date
    public private(set) var firstNumber = 1
    public private(set) var skipped: [Int] = []
    public var categoryID: UUID?
    public var accountID: UUID?
    /// How many days before it's due to send a reminder. nil for none.
    public var remindDays: Int?

    public init(name: String, amount: Paise, every: Every = .month, firstDue: Date, remindDays: Int? = 1, categoryID: UUID? = nil, accountID: UUID? = nil) {
        self.name = name
        self.amount = amount
        self.every = every
        self.firstDue = Calendar.current.startOfDay(for: firstDue)
        self.remindDays = remindDays
        self.categoryID = categoryID
        self.accountID = accountID
    }

    public func dueDate(_ number: Int, calendar: Calendar = .current) -> Date {
        let steps = number - firstNumber
        return calendar.date(byAdding: every == .week ? .day : .month, value: steps * (every == .week ? 7 : every.months), to: firstDue) ?? firstDue
    }

    /// Moves the payment with this number, and all after it. Payments already made keep their numbers, so they stay paid.
    public mutating func reschedule(every: Every, nextDue: Date, number: Int, calendar: Calendar = .current) {
        guard every != self.every || !calendar.isDate(nextDue, inSameDayAs: dueDate(number, calendar: calendar)) else { return }
        self.every = every
        firstDue = calendar.startOfDay(for: nextDue)
        firstNumber = number
        skipped.removeAll { $0 < number }
    }

    mutating func skip(_ number: Int) { if !skipped.contains(number) { skipped.append(number) } }

    public static let reminderChoices: [Int?] = [nil, 0, 1, 3, 7]
    public static func reminderTitle(_ days: Int?) -> String {
        switch days {
        case nil: "Never"
        case 0: "On the day"
        case 1: "1 day before"
        case let days?: "\(days) days before"
        }
    }

    /// Names to pick from, with the starter category each belongs to.
    public static let suggestions: [(name: String, category: String?)] = [
        ("Rent", "Rent"), ("Cook", nil), ("Maid", nil), ("Milk", "Groceries"), ("Electricity", "Bills"), ("Internet", "Bills"), ("School fees", nil),
    ]

    /// A month back at most, so a wrong year doesn't create hundreds of late payments.
    public static func earliestDue(_ current: Date?) -> Date {
        let limit = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
        return Calendar.current.startOfDay(for: min(limit, current ?? limit))
    }

    /// What it comes to in an average month.
    public var monthlyCost: Paise { every == .week ? amount * 52 / 12 : amount / every.months }
}

/// Marks an expense as one payment of a recurring one.
public struct RecurringLink: Codable, Hashable {
    public var recurringID: UUID
    public var number: Int
    public init(recurringID: UUID, number: Int) { self.recurringID = recurringID; self.number = number }
}

/// One time a recurring payment is due.
public struct RecurringDue: Identifiable, Equatable, DueItem {
    public let recurring: Recurring
    public let number: Int
    public let due: Date
    public let payment: Expense?
    public var isPaid: Bool { payment != nil }
    public var amount: Paise { payment?.amount ?? recurring.amount }
    public var id: String { Self.id(recurring.id, number) }
    public static let idPrefix = "recurring-"
    public static func id(_ recurring: UUID, _ number: Int) -> String { "\(idPrefix)\(recurring.uuidString)-\(number)" }
}

extension AppData {
    private func payments(of item: Recurring) -> [Int: Expense] {
        Dictionary(expenses.compactMap { e in e.recurring?.recurringID == item.id ? (e.recurring!.number, e) : nil }, uniquingKeysWith: { first, _ in first })
    }

    /// Paid and unpaid, leaving out skipped ones, oldest first.
    private func dues(of item: Recurring, through end: Date, calendar: Calendar) -> [RecurringDue] {
        let paid = payments(of: item), skipped = Set(item.skipped)
        var list: [RecurringDue] = []
        for number in item.firstNumber..<(item.firstNumber + 2000) {
            let due = item.dueDate(number, calendar: calendar)
            if due > end { break }
            if !skipped.contains(number) { list.append(RecurringDue(recurring: item, number: number, due: due, payment: paid[number])) }
        }
        return list
    }

    public func nextDue(for item: Recurring, calendar: Calendar = .current) -> RecurringDue {
        let done = Set(payments(of: item).keys).union(item.skipped)
        var number = item.firstNumber
        while done.contains(number) { number += 1 }
        return RecurringDue(recurring: item, number: number, due: item.dueDate(number, calendar: calendar), payment: nil)
    }

    public func recurring(dueInMonthOf date: Date, calendar: Calendar = .current) -> [RecurringDue] {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return [] }
        return recurring.flatMap { dues(of: $0, through: month.end.addingTimeInterval(-1), calendar: calendar) }
            .filter { $0.due >= month.start }.sorted(by: Self.sooner)
    }

    /// Unpaid and either late or due within the reminder window.
    public func recurringNeedingAttention(at now: Date = Date(), calendar: Calendar = .current) -> [RecurringDue] {
        let end = calendar.date(byAdding: .day, value: Loan.reminderDays, to: now) ?? now
        return recurring.flatMap { dues(of: $0, through: end, calendar: calendar) }.filter { !$0.isPaid }.sorted(by: Self.sooner)
    }

    private static func sooner(_ a: RecurringDue, _ b: RecurringDue) -> Bool { (a.due, a.recurring.name) < (b.due, b.recurring.name) }

    /// Reminders for EMIs and recurring payments together. Soonest first.
    public func paymentReminders(after now: Date = Date(), limit: Int = 60, calendar: Calendar = .current) -> [EMIReminder] {
        let end = calendar.date(byAdding: .year, value: 1, to: now) ?? now
        let others = recurring.flatMap { dues(of: $0, through: end, calendar: calendar) }.compactMap { item -> EMIReminder? in
            guard !item.isPaid, let days = item.recurring.remindDays,
                  let fire = Self.reminderTime(for: item.due, days: days, calendar: calendar), fire > now else { return nil }
            return EMIReminder(id: item.id, fireDate: fire, title: item.recurring.name, amount: item.recurring.amount, due: item.due, isEMI: false)
        }
        return Array((emiReminders(after: now, limit: limit, calendar: calendar) + others).sorted { $0.fireDate < $1.fireDate }.prefix(limit))
    }

    /// Records the payment as an expense. Does nothing if it's already paid.
    @discardableResult
    public mutating func payRecurring(_ item: RecurringDue, amount: Paise, date: Date, accountID: UUID?, reference: String?) -> UUID? {
        guard let current = recurring.first(where: { $0.id == item.recurring.id }), payments(of: current)[item.number] == nil else { return nil }
        var expense = Expense(amount: amount, date: date, categoryID: current.categoryID, accountID: accountID, reference: reference, note: current.name)
        expense.recurring = RecurringLink(recurringID: current.id, number: item.number)
        expenses.append(expense)
        return expense.id
    }

    /// Adds a recurring payment, or changes the one `item` belongs to from that payment on.
    public mutating func saveRecurring(_ item: RecurringDue?, name: String, amount: Paise, every: Recurring.Every, nextDue: Date, remindDays: Int?,
                                       categoryID: UUID?, accountID: UUID?) {
        guard let item else {
            recurring.append(Recurring(name: name, amount: amount, every: every, firstDue: nextDue, remindDays: remindDays, categoryID: categoryID, accountID: accountID))
            return
        }
        // It may have been deleted on the other device meanwhile.
        guard let i = recurring.firstIndex(where: { $0.id == item.recurring.id }) else { return }
        recurring[i].name = name
        recurring[i].amount = amount
        recurring[i].remindDays = remindDays
        recurring[i].categoryID = categoryID
        recurring[i].accountID = accountID
        recurring[i].reschedule(every: every, nextDue: nextDue, number: item.number)
    }

    /// Passes over one payment without recording anything.
    public mutating func skipRecurring(_ item: RecurringDue) {
        guard let i = recurring.firstIndex(where: { $0.id == item.recurring.id }) else { return }
        recurring[i].skip(item.number)
    }

    /// Payments already made stay in Transactions.
    public mutating func deleteRecurring(_ id: UUID) {
        recurring.removeAll { $0.id == id }
        for i in expenses.indices where expenses[i].recurring?.recurringID == id { expenses[i].recurring = nil }
    }
}

extension Array where Element == RecurringDue {
    /// "₹28,000 due in January, ₹6,000 left to pay."
    public func monthSummary(_ month: Date) -> String {
        let name = month.formatted(.dateTime.month(.wide))
        let total = reduce(0) { $0 + $1.amount }, left = reduce(0) { $1.isPaid ? $0 : $0 + $1.amount }
        if isEmpty { return "Nothing due in \(name)." }
        return "\(Money.format(total)) due in \(name), " + (left == 0 ? "all paid." : "\(Money.format(left)) left to pay.")
    }
}
