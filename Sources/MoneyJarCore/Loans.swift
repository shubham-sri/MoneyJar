import Foundation

/// A loan or purchase being paid off in monthly instalments.
public struct Loan: Codable, Identifiable, Hashable {
    public var id = UUID()
    /// What it's for. Optional; the provider is shown when empty.
    public var name: String
    public var provider: String
    /// The amount borrowed.
    public var principal: Paise
    /// Yearly interest in hundredths of a percent: 10.5% is 1050.
    public var rate: Int
    /// Number of monthly instalments.
    public var tenure: Int
    public var startDate: Date
    /// Day of the month, 1 to 31. Shorter months use their last day.
    public var dueDay: Int
    /// Months from the start date's month to the first EMI.
    public var firstOffset: Int
    /// The lender's own EMI, when it differs from the calculated one.
    public var customEMI: Paise?
    /// Instalments paid before the loan was added here. They have no transactions.
    public var paidBefore: Int
    public var accountID: UUID?

    public init(name: String = "", provider: String, principal: Paise, rate: Int, tenure: Int, startDate: Date,
                dueDay: Int, firstOffset: Int = 1, customEMI: Paise? = nil, paidBefore: Int = 0, accountID: UUID? = nil) {
        self.name = name
        self.provider = provider
        self.principal = principal
        self.rate = rate
        self.tenure = tenure
        self.startDate = startDate
        self.dueDay = dueDay
        self.firstOffset = firstOffset
        self.customEMI = customEMI
        self.paidBefore = paidBefore
        self.accountID = accountID
    }

    public var title: String { name.isEmpty ? provider : name }
}

/// Marks an expense as the payment of one instalment.
public struct EMILink: Codable, Hashable {
    public var loanID: UUID
    public var number: Int
    public init(loanID: UUID, number: Int) { self.loanID = loanID; self.number = number }
}

public struct Instalment: Identifiable, Equatable {
    public let number: Int
    public let due: Date
    public let principal: Paise
    public let interest: Paise
    /// Still owed after this instalment.
    public let balance: Paise
    public var amount: Paise { principal + interest }
    public var id: Int { number }
}

public enum DueStatus: Equatable { case paid, overdue, dueSoon, upcoming }

/// Something to pay by a certain day: an EMI or a recurring payment.
public protocol DueItem {
    var due: Date { get }
    var isPaid: Bool { get }
}

extension DueItem {
    /// Whole days until it's due; negative once it's late.
    public func daysLeft(from now: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day ?? 0
    }

    public func status(at now: Date = Date(), calendar: Calendar = .current) -> DueStatus {
        if isPaid { return .paid }
        let days = daysLeft(from: now, calendar: calendar)
        return days < 0 ? .overdue : days <= Loan.reminderDays ? .dueSoon : .upcoming
    }
}

public struct EMI: Identifiable, Equatable, DueItem {
    public let loan: Loan
    public let instalment: Instalment
    public let isPaid: Bool
    /// The transaction, unless it was paid before the loan was added.
    public let payment: Expense?
    public var id: String { EMI.id(loan.id, instalment.number) }
    public static func id(_ loan: UUID, _ number: Int) -> String { "emi-\(loan.uuidString)-\(number)" }
    public var due: Date { instalment.due }
}

extension Loan {
    public static let reminderDays = 3
    public static let maxTenure = 480

    /// Reads "10.5" as 1050. Zero is allowed, for no-cost EMIs.
    public static func parseRate(_ text: String) -> Int? {
        let cleaned = text.filter { !$0.isWhitespace && $0 != "%" }
        guard cleaned.range(of: #"^[0-9]{1,2}(\.[0-9]{0,2})?$"#, options: .regularExpression) != nil else { return nil }
        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        let fraction = parts.count > 1 ? String(parts[1]).padding(toLength: 2, withPad: "0", startingAt: 0) : "00"
        return (Int(parts[0]) ?? 0) * 100 + (Int(fraction) ?? 0)
    }

    public static func formatRate(_ rate: Int) -> String {
        var text = String(format: "%d.%02d", rate / 100, rate % 100)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private var monthlyRate: Double { Double(rate) / 120_000 }

    /// The standard reducing-balance EMI, to the nearest rupee as lenders do.
    public var calculatedEMI: Paise {
        guard tenure > 0 else { return 0 }
        let p = Double(principal), r = monthlyRate, n = Double(tenure)
        let exact = r == 0 ? p / n : p * r * pow(1 + r, n) / (pow(1 + r, n) - 1)
        return max(Int((exact / 100).rounded()) * 100, 100)
    }

    public var emi: Paise { customEMI ?? calculatedEMI }

    public func dueDate(_ number: Int, calendar: Calendar = .current) -> Date {
        let start = calendar.dateInterval(of: .month, for: startDate)?.start ?? startDate
        let month = calendar.date(byAdding: .month, value: firstOffset + number - 1, to: start) ?? start
        let days = calendar.range(of: .day, in: .month, for: month)?.count ?? 28
        return calendar.date(byAdding: .day, value: min(max(dueDay, 1), days) - 1, to: month) ?? month
    }

    /// Every instalment. The last one clears whatever rounding left behind.
    /// Empty when the EMI doesn't even cover the interest.
    public func schedule(calendar: Calendar = .current) -> [Instalment] {
        guard principal > 0, (1...Self.maxTenure).contains(tenure) else { return [] }
        var balance = principal
        var list: [Instalment] = []
        for number in 1...tenure {
            let interest = Int((Double(balance) * monthlyRate).rounded())
            let part = number == tenure ? balance : min(emi - interest, balance)
            guard part > 0 else { return [] }
            balance -= part
            list.append(Instalment(number: number, due: dueDate(number, calendar: calendar), principal: part, interest: interest, balance: balance))
            if balance == 0 { break }
        }
        return list
    }

    /// False when a lender's EMI is too small to clear the loan within the tenure.
    public var emiCoversLoan: Bool {
        guard let last = schedule().last else { return false }
        return customEMI == nil || last.amount <= emi + emi / 2
    }
}

public struct EMIReminder: Equatable {
    public let id: String
    public let fireDate: Date
    public let title: String
    public let amount: Paise
    public let due: Date
    public var isEMI = true
}

extension AppData {
    /// 9 in the morning.
    static func reminderTime(for due: Date, days: Int = Loan.reminderDays, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: -days, to: due).flatMap { calendar.date(bySettingHour: 9, minute: 0, second: 0, of: $0) }
    }

    public func emis(for loan: Loan, calendar: Calendar = .current) -> [EMI] {
        let payments = Dictionary(expenses.compactMap { e in e.emi?.loanID == loan.id ? (e.emi!.number, e) : nil }, uniquingKeysWith: { first, _ in first })
        return loan.schedule(calendar: calendar).map {
            EMI(loan: loan, instalment: $0, isPaid: $0.number <= loan.paidBefore || payments[$0.number] != nil, payment: payments[$0.number])
        }
    }

    public func nextEMI(for loan: Loan) -> EMI? { emis(for: loan).first { !$0.isPaid } }

    /// Principal still to be paid.
    public func outstanding(for loan: Loan) -> Paise {
        emis(for: loan).reduce(0) { $1.isPaid ? $0 : $0 + $1.instalment.principal }
    }

    public func emis(dueInMonthOf date: Date, calendar: Calendar = .current) -> [EMI] {
        loans.flatMap { emis(for: $0, calendar: calendar) }
            .filter { calendar.isDate($0.instalment.due, equalTo: date, toGranularity: .month) }
            .sorted { ($0.instalment.due, $0.loan.title) < ($1.instalment.due, $1.loan.title) }
    }

    /// Unpaid and either late or due within the reminder window.
    public func emisNeedingAttention(at now: Date = Date(), calendar: Calendar = .current) -> [EMI] {
        loans.flatMap { emis(for: $0, calendar: calendar) }
            .filter { [.overdue, .dueSoon].contains($0.status(at: now, calendar: calendar)) }
            .sorted { $0.instalment.due < $1.instalment.due }
    }

    /// Reminders for 9 in the morning, three days before each unpaid EMI. Soonest first.
    public func emiReminders(after now: Date = Date(), limit: Int = 60, calendar: Calendar = .current) -> [EMIReminder] {
        let all = loans.flatMap { emis(for: $0, calendar: calendar) }.compactMap { emi -> EMIReminder? in
            guard !emi.isPaid, let fire = Self.reminderTime(for: emi.due, calendar: calendar), fire > now else { return nil }
            return EMIReminder(id: emi.id, fireDate: fire, title: emi.loan.title, amount: emi.instalment.amount, due: emi.instalment.due)
        }
        return Array(all.sorted { $0.fireDate < $1.fireDate }.prefix(limit))
    }

    /// Records the payment as an expense in the "EMI" category. Does nothing if it's already paid.
    @discardableResult
    public mutating func payEMI(_ emi: EMI, amount: Paise, date: Date, accountID: UUID?, reference: String?) -> UUID? {
        guard let loan = loans.first(where: { $0.id == emi.loan.id }),
              let current = emis(for: loan).first(where: { $0.instalment.number == emi.instalment.number }), !current.isPaid else { return nil }
        var expense = Expense(amount: amount, date: date, categoryID: Self.addName("EMI", to: &categories), accountID: accountID,
                              reference: reference, note: "\(loan.title) EMI \(emi.instalment.number) of \(emis(for: loan).count)")
        expense.emi = EMILink(loanID: loan.id, number: emi.instalment.number)
        expenses.append(expense)
        return expense.id
    }

    /// Removes the loan. Payments already made stay in Transactions.
    public mutating func deleteLoan(_ id: UUID) {
        loans.removeAll { $0.id == id }
        for i in expenses.indices where expenses[i].emi?.loanID == id { expenses[i].emi = nil }
    }
}
