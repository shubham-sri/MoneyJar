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
    /// The account the money came from.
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

    public init(title: String, bank: String, last4: String? = nil) {
        self.title = title
        self.bank = bank
        self.last4 = last4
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

/// Money received, such as a salary.
public struct Income: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var amount: Paise
    public var date: Date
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

public struct Expense: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var amount: Paise
    public var date: Date
    public var categoryID: UUID?
    public var accountID: UUID?
    public var reference: String?
    public var note: String
    /// Set when this expense is an EMI payment.
    public var emi: EMILink?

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

public struct AppData: Codable, Equatable {
    public var jars: [Jar] = []
    public var entries: [JarEntry] = []
    public var expenses: [Expense] = []
    public var incomes: [Income] = []
    public var accounts: [Account] = []
    public var incomeSources: [NamedItem] = []
    public var categories: [NamedItem] = []
    public var loans: [Loan] = []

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
        for i in loans.indices where loans[i].accountID == id { loans[i].accountID = nil }
    }

    public func recordCount(forAccount id: UUID) -> Int {
        expenses.filter { $0.accountID == id }.count + incomes.filter { $0.accountID == id }.count
            + entries.filter { $0.accountID == id }.count
    }

    public mutating func deleteIncomeSource(_ id: UUID) {
        incomeSources.removeAll { $0.id == id }
        for i in incomes.indices where incomes[i].sourceID == id { incomes[i].sourceID = nil }
    }

    public mutating func deleteCategory(_ id: UUID) {
        categories.removeAll { $0.id == id }
        for i in expenses.indices where expenses[i].categoryID == id { expenses[i].categoryID = nil }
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
