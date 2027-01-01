import Foundation

/// All money is stored as whole paise, so totals never pick up rounding errors.
public typealias Paise = Int

public struct Jar: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var goal: Paise
    public var monthly: Paise?
    public var upiID: String?
    public var payeeName: String?
    /// Where money for this jar usually comes from; preselected when putting money in.
    public var accountID: UUID?
    /// The account this jar's money is kept in. Kept here and not on each entry, so changing it changes every transfer to the jar.
    public var bankID: UUID?
    public var color: String
    public var createdAt = Date()

    public init(name: String, goal: Paise, monthly: Paise? = nil, upiID: String? = nil,
                payeeName: String? = nil, color: String = "pine") {
        self.name = name
        self.goal = goal
        self.monthly = monthly
        self.upiID = upiID
        self.payeeName = payeeName
        self.color = color
    }
}

public struct JarEntry: Codable, Identifiable, Hashable {
    public enum Kind: String, Codable { case monthly, custom, withdrawal }
    public var id = UUID()
    public var jarID: UUID
    /// Always positive; `kind` decides the direction.
    public var amount: Paise
    public var kind: Kind
    public var date: Date
    /// The account the money came from, or went back to when it was taken out.
    public var accountID: UUID?
    public var reference: String?
    public var note: String

    public init(jarID: UUID, amount: Paise, kind: Kind, date: Date = Date(),
                accountID: UUID? = nil, reference: String? = nil, note: String = "") {
        self.accountID = accountID
        self.jarID = jarID
        self.amount = amount
        self.kind = kind
        self.date = date
        self.reference = reference
        self.note = note
    }

    public var signedAmount: Paise { kind == .withdrawal ? -amount : amount }
}

public struct NamedItem: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public init(name: String) { self.name = name }
}

/// One of the user's own accounts, such as "Salary account" at HDFC Bank ending 4821.
public struct Account: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var title: String
    public var bank: String
    public var last4: String?
    /// What was in the account before anything was recorded here. Part of what's left, never of what was received.
    public var opening: Paise?

    public init(title: String, bank: String, last4: String? = nil, opening: Paise? = nil) {
        self.title = title
        self.bank = bank
        self.last4 = last4
        self.opening = opening
    }

    /// "HDFC Bank, ending 4821"
    public var detail: String { last4.map { "\(bank), ending \($0)" } ?? bank }

    public static let commonBanks = [
        "HDFC Bank", "ICICI Bank", "State Bank of India", "Axis Bank", "Kotak Mahindra Bank", "Bank of Baroda",
        "Punjab National Bank", "Canara Bank", "Union Bank of India", "IndusInd Bank", "IDFC FIRST Bank", "Yes Bank",
        "Bank of India", "Indian Bank", "Central Bank of India", "Federal Bank", "RBL Bank", "AU Small Finance Bank",
        "Bandhan Bank", "IDBI Bank", "Indian Overseas Bank", "UCO Bank", "South Indian Bank", "Karnataka Bank",
        "Airtel Payments Bank", "India Post Payments Bank", "Paytm Wallet", "Cash",
    ]
}

/// Counts in the month of its date, or in the month before or after it: a salary paid on 31 January can count in February.
public protocol Accounted {
    var date: Date { get }
    /// -1 for the month before, 1 for the month after. nil for the month of the date, as in records from before this existed.
    var monthShift: Int? { get set }
}

extension Accounted {
    /// Always -1, 0 or 1.
    public var accountingShift: Int {
        get { min(max(monthShift ?? 0, -1), 1) }
        set { monthShift = newValue == 0 ? nil : min(max(newValue, -1), 1) }
    }

    /// The first day of the month this counts in.
    public func accountingMonth(calendar: Calendar = .current) -> Date { Self.accountingMonth(of: date, shift: accountingShift, calendar: calendar) }

    public static func accountingMonth(of date: Date, shift: Int, calendar: Calendar = .current) -> Date {
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? date
        return calendar.date(byAdding: .month, value: shift, to: start) ?? start
    }

    func counts(inMonthOf month: Date, calendar: Calendar) -> Bool {
        calendar.isDate(accountingShift == 0 ? date : accountingMonth(calendar: calendar), equalTo: month, toGranularity: .month)
    }

    /// The day it falls on in the month it counts in. Something from the month before is there from the first day,
    /// and something from the month after is added on the last.
    func accountingDay(calendar: Calendar) -> Int {
        switch accountingShift {
        case 1: 1
        case -1: calendar.range(of: .day, in: .month, for: accountingMonth(calendar: calendar))?.count ?? 31
        default: calendar.component(.day, from: date)
        }
    }
}

/// Money received, such as a salary.
public struct Income: Codable, Identifiable, Hashable, Accounted {
    public var id = UUID()
    public var amount: Paise
    public var date: Date
    public var monthShift: Int?
    public var sourceID: UUID?
    public var accountID: UUID?
    public var reference: String?
    public var note: String

    public init(amount: Paise, date: Date = Date(), sourceID: UUID? = nil, accountID: UUID? = nil,
                reference: String? = nil, note: String = "") {
        self.amount = amount
        self.date = date
        self.sourceID = sourceID
        self.accountID = accountID
        self.reference = reference
        self.note = note
    }
}

public struct Expense: Codable, Identifiable, Hashable, Accounted {
    public var id = UUID()
    public var amount: Paise
    public var date: Date
    public var monthShift: Int?
    public var categoryID: UUID?
    public var accountID: UUID?
    public var reference: String?
    public var note: String
    /// Set when this expense is an EMI payment.
    public var emi: EMILink?
    /// Set when this expense pays a recurring payment.
    public var recurring: RecurringLink?

    public init(amount: Paise, date: Date = Date(), categoryID: UUID? = nil, accountID: UUID? = nil,
                reference: String? = nil, note: String = "") {
        self.amount = amount
        self.date = date
        self.categoryID = categoryID
        self.accountID = accountID
        self.reference = reference
        self.note = note
    }
}

/// Money moved between two of the user's own accounts. Neither income nor spending.
public struct Transfer: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var amount: Paise
    public var date: Date
    /// nil only once that account has been deleted.
    public var fromID: UUID?
    public var toID: UUID?
    public var reference: String?
    public var note: String

    public init(amount: Paise, date: Date = Date(), fromID: UUID?, toID: UUID?, reference: String? = nil, note: String = "") {
        self.amount = amount
        self.date = date
        self.fromID = fromID
        self.toID = toID
        self.reference = reference
        self.note = note
    }
}

public struct AppData: Codable, Equatable {
    public var jars: [Jar] = []
    public var entries: [JarEntry] = []
    public var expenses: [Expense] = []
    public var incomes: [Income] = []
    public var accounts: [Account] = []
    public var incomeSources: [NamedItem] = []
    public var categories: [NamedItem] = []
    public var loans: [Loan] = []
    public var recurring: [Recurring] = []
    public var transfers: [Transfer] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jars = try c.decode([Jar].self, forKey: .jars)
        entries = try c.decode([JarEntry].self, forKey: .entries)
        expenses = try c.decode([Expense].self, forKey: .expenses)
        incomes = try c.decode([Income].self, forKey: .incomes)
        accounts = try c.decode([Account].self, forKey: .accounts)
        incomeSources = try c.decode([NamedItem].self, forKey: .incomeSources)
        categories = try c.decode([NamedItem].self, forKey: .categories)
        // Added in 1.2, so data and backups from earlier versions don't have it.
        loans = try c.decodeIfPresent([Loan].self, forKey: .loans) ?? []
        recurring = try c.decodeIfPresent([Recurring].self, forKey: .recurring) ?? []
        transfers = try c.decodeIfPresent([Transfer].self, forKey: .transfers) ?? []
    }

    public static func starter() -> AppData {
        var data = AppData()
        data.categories = ["Groceries", "Clothing", "Rent", "Bills", "Travel", "Eating out", "Health"]
            .map(NamedItem.init(name:))
        data.incomeSources = ["Salary", "Freelance", "Interest", "Refund", "Gift"].map(NamedItem.init(name:))
        return data
    }

    public func entries(for jar: UUID) -> [JarEntry] {
        entries.filter { $0.jarID == jar }.sorted { $0.date > $1.date }
    }

    public func saved(in jar: UUID) -> Paise {
        entries.reduce(0) { $1.jarID == jar ? $0 + $1.signedAmount : $0 }
    }

    /// Money put in during the given month. Withdrawals don't undo a contribution.
    public func contributed(to jar: UUID, inMonthOf date: Date, calendar: Calendar = .current) -> Paise {
        entries.reduce(0) {
            $1.jarID == jar && $1.kind != .withdrawal
                && calendar.isDate($1.date, equalTo: date, toGranularity: .month) ? $0 + $1.amount : $0
        }
    }

    /// The month a jar fills up if only the monthly amount goes in.
    public func projectedFinish(for jar: Jar, from now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let monthly = jar.monthly, monthly > 0 else { return nil }
        let remaining = jar.goal - saved(in: jar.id)
        guard remaining > 0 else { return nil }
        let months = (remaining + monthly - 1) / monthly
        // This month still counts if its contribution hasn't been made.
        let offset = contributed(to: jar.id, inMonthOf: now, calendar: calendar) >= monthly ? months : months - 1
        guard offset <= 1200 else { return nil }
        return calendar.date(byAdding: .month, value: offset, to: now)
    }

    public mutating func deleteJar(_ id: UUID) {
        jars.removeAll { $0.id == id }
        entries.removeAll { $0.jarID == id }
    }

    /// Removes the account but keeps every record that used it.
    public mutating func deleteAccount(_ id: UUID) {
        accounts.removeAll { $0.id == id }
        for i in expenses.indices where expenses[i].accountID == id { expenses[i].accountID = nil }
        for i in incomes.indices where incomes[i].accountID == id { incomes[i].accountID = nil }
        for i in entries.indices where entries[i].accountID == id { entries[i].accountID = nil }
        for i in jars.indices where jars[i].accountID == id { jars[i].accountID = nil }
        for i in jars.indices where jars[i].bankID == id { jars[i].bankID = nil }
        for i in loans.indices where loans[i].accountID == id { loans[i].accountID = nil }
        for i in recurring.indices where recurring[i].accountID == id { recurring[i].accountID = nil }
        for i in transfers.indices {
            if transfers[i].fromID == id { transfers[i].fromID = nil }
            if transfers[i].toID == id { transfers[i].toID = nil }
        }
    }

    public func recordCount(forAccount id: UUID) -> Int {
        expenses.filter { $0.accountID == id }.count + incomes.filter { $0.accountID == id }.count
            + entries.filter { $0.accountID == id }.count + transfers.filter { $0.fromID == id || $0.toID == id }.count
    }

    /// Changes an entry already in a jar.
    public mutating func saveEntry(_ entry: JarEntry) {
        if let i = entries.firstIndex(where: { $0.id == entry.id }) { entries[i] = entry }
    }

    /// Whether changing an entry to this would leave its jar holding less than nothing.
    public func overdraws(_ entry: JarEntry) -> Bool {
        let now = saved(in: entry.jarID)
        let after = now - (entries.first { $0.id == entry.id }?.signedAmount ?? 0) + entry.signedAmount
        return after < 0 && after < now
    }

    public mutating func saveTransfer(_ transfer: Transfer) {
        if let i = transfers.firstIndex(where: { $0.id == transfer.id }) { transfers[i] = transfer } else { transfers.append(transfer) }
    }

    public mutating func deleteIncomeSource(_ id: UUID) {
        incomeSources.removeAll { $0.id == id }
        for i in incomes.indices where incomes[i].sourceID == id { incomes[i].sourceID = nil }
    }

    public mutating func deleteCategory(_ id: UUID) {
        categories.removeAll { $0.id == id }
        for i in expenses.indices where expenses[i].categoryID == id { expenses[i].categoryID = nil }
        for i in recurring.indices where recurring[i].categoryID == id { recurring[i].categoryID = nil }
    }

    /// Adds a name, or returns the existing item if that name is already there.
    public static func addName(_ raw: String, to list: inout [NamedItem]) -> UUID? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let match = list.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            return match.id
        }
        let item = NamedItem(name: name)
        list.append(item)
        return item.id
    }
}
