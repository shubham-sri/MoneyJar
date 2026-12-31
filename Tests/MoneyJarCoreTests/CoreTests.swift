import CryptoKit
import Foundation
import LocalAuthentication
import Testing
@testable import MoneyJarCore

private func tempVault() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("mj-\(UUID())/data.vault")
}

private func sample() -> AppData {
    var d = AppData.starter()
    let jar = Jar(name: "Goa trip", goal: 50_000_00, monthly: 5_000_00, upiID: "me@okhdfcbank")
    d.jars = [jar]
    d.entries = [JarEntry(jarID: jar.id, amount: 5_000_00, kind: .monthly, reference: "4821")]
    d.expenses = [Expense(amount: 499_50, categoryID: d.categories[0].id, note: "SECRETNOTE")]
    return d
}

@Test func moneyParsing() {
    #expect(Money.parse("1,50,000") == 150_000_00)
    #expect(Money.parse("₹ 499.5") == 499_50)
    #expect(Money.parse("0.07") == 7)
    for bad in ["", "0", "-5", "12abc", "1.234", "1.2.3", "."] { #expect(Money.parse(bad) == nil, "\(bad)") }
    #expect(Money.format(1_50_000_00) == "₹1,50,000")
    #expect(Money.format(1_23_45_678_05) == "₹1,23,45,678.05")
    #expect(Money.format(-99900) == "−₹999")
    #expect(Money.format(0) == "₹0")
}

@Test func upiLink() {
    #expect(UPI.link(id: "me@okaxis", payee: "Asha & Co", amount: 5000_00, note: "Goa trip / 2027!") ==
        "upi://pay?pa=me@okaxis&pn=Asha%20%26%20Co&am=5000.00&cu=INR&tn=Goa%20trip%20%202027")
    #expect(UPI.isValidID("9876543210@ybl"))
    for bad in ["nope", "a b@ybl", "x@", "me@ok&am=1", "@ybl"] { #expect(!UPI.isValidID(bad)) }
    #expect(Reference.clean("UTR 412345674821") == "4821")
    #expect(!Reference.isValid("482"))
}

@Test func jarMaths() throws {
    var d = sample()
    let jar = d.jars[0]
    #expect(d.saved(in: jar.id) == 5_000_00)
    d.entries.append(JarEntry(jarID: jar.id, amount: 1_000_00, kind: .withdrawal))
    #expect(d.saved(in: jar.id) == 4_000_00)
    #expect(d.contributed(to: jar.id, inMonthOf: Date()) == 5_000_00)
    // 46,000 left at 5,000 a month is 10 more months, and this month is already paid.
    let finish = try #require(d.projectedFinish(for: jar))
    let expected = Calendar.current.date(byAdding: .month, value: 10, to: Date())!
    #expect(Calendar.current.isDate(finish, equalTo: expected, toGranularity: .month))
    let category = d.categories[0].id
    d.deleteCategory(category)
    #expect(d.expenses[0].categoryID == nil)
    let count = d.categories.count
    let id = AppData.addName(" clothing ", to: &d.categories)
    #expect(d.categories.count == count && id == d.categories.first { $0.name == "Clothing" }?.id)
}

@Test(arguments: [true, false]) func vaultRoundTrip(enclave: Bool) throws {
    if enclave && !SecureEnclave.isAvailable { return }
    let url = tempVault()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let session = try VaultSession.create(at: url, pin: "482913", contents: .init(data: sample()), useSecureEnclave: enclave)
    #expect(throws: VaultError.self) { try VaultSession.open(at: url, pin: "482914") }
    let (_, contents) = try VaultSession.open(at: url, pin: "482913")
    #expect(contents.data.jars[0].name == "Goa trip")

    try session.changePIN(from: "482913", to: "775533")
    #expect(throws: VaultError.self) { try VaultSession.open(at: url, pin: "482913") }
    #expect(throws: VaultError.self) { try session.changePIN(from: "000000", to: "111111") }
    _ = try VaultSession.open(at: url, pin: "775533")

    let raw = try String(contentsOf: url, encoding: .utf8)
    #expect(!raw.contains("Goa trip") && !raw.contains("SECRETNOTE"))
    let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
}

// Virtual Macs, such as GitHub's, have no fingerprint to enrol.
@Test(.enabled(if: SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)))
func touchIDEnrolment() throws {
    let url = tempVault()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let session = try VaultSession.create(at: url, pin: "482913", contents: .init())
    #expect(!VaultSession.hasTouchID(at: url))
    try session.enableTouchID()
    #expect(VaultSession.hasTouchID(at: url))
    _ = try VaultSession.open(at: url, pin: "482913")
}

@Test func backupRoundTrip() throws {
    let data = sample()
    let keys = try BackupKeys.generate(passphrase: "correct horse battery")
    let raw = try BackupFile.make(data, keys: keys)
    let file = try BackupFile.read(raw)

    #expect(try file.open(with: .passphrase("correct horse battery")).data == data)
    #expect(try file.open(with: .recoveryKeyFile(keys.recoveryKeyFile)).data == data)
    #expect(try file.open(with: .passphrase("correct horse battery")).keys == keys)
    #expect(throws: BackupError.self) { try file.open(with: .passphrase("wrong")) }
    let other = try BackupKeys.generate(passphrase: "x")
    #expect(throws: BackupError.self) { try file.open(with: .recoveryKeyFile(other.recoveryKeyFile)) }

    // Neither the data nor the bare private key is readable in the file.
    let text = String(decoding: raw, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
    #expect(!text.contains("Goa trip") && !text.contains(keys.privateKey.base64EncodedString()))
}

@Test func backupKeepsEMIsAndTheirPayments() throws {
    var data = sample()
    data.loans = [loan()]
    data.payEMI(try #require(data.nextEMI(for: data.loans[0])), amount: 8_885_00, date: Date(), accountID: nil, reference: nil)
    let keys = try BackupKeys.generate(passphrase: "correct horse battery")
    let restored = try BackupFile.read(BackupFile.make(data, keys: keys)).open(with: .passphrase("correct horse battery")).data
    #expect(restored == data && restored.loans.count == 1 && restored.nextEMI(for: restored.loans[0])?.instalment.number == 2)
}

@Test func jarDepositsAreSelfTransfers() {
    let d = analyticsSample()
    // Deposits only, in their own month, and never counted as spending.
    #expect(d.selfTransfers(inMonthOf: day(2026, 2, 10)).map(\.amount) == [200_00])
    #expect(d.selfTransfers(inMonthOf: day(2026, 1, 10)).isEmpty)
    #expect(d.totals(inMonthOf: day(2026, 2, 10)).spent == 450_00 && d.transactionCount == 8)
}

@Test func backupRejectsTamperingAndForgery() throws {
    let keys = try BackupKeys.generate(passphrase: "correct horse battery")
    let raw = try BackupFile.make(sample(), keys: keys)
    let good = try BackupFile.read(raw)

    var bytes = good.ciphertext
    bytes[bytes.startIndex] ^= 1
    let flipped = BackupFile(createdAt: good.createdAt, publicKey: good.publicKey, lockedPrivateKey: good.lockedPrivateKey,
                             encapsulatedKey: good.encapsulatedKey, ciphertext: bytes)
    #expect(throws: BackupError.self) { try flipped.open(with: .passphrase("correct horse battery")) }

    let redated = BackupFile(createdAt: good.createdAt.addingTimeInterval(60), publicKey: good.publicKey,
                             lockedPrivateKey: good.lockedPrivateKey, encapsulatedKey: good.encapsulatedKey, ciphertext: good.ciphertext)
    #expect(throws: BackupError.self) { try redated.open(with: .passphrase("correct horse battery")) }

    // An attacker with only the public key encrypts fake data to it.
    let info = Data("moneyjar-backup|1|\(Int(good.createdAt.timeIntervalSince1970))|".utf8) + good.publicKey
    var sender = try HPKE.Sender(recipientKey: Curve25519.KeyAgreement.PublicKey(rawRepresentation: good.publicKey),
                                 ciphersuite: .Curve25519_SHA256_ChachaPoly, info: info)
    let fake = try sender.seal(JSONEncoder().encode(AppData()))
    let forged = BackupFile(createdAt: good.createdAt, publicKey: good.publicKey, lockedPrivateKey: good.lockedPrivateKey,
                            encapsulatedKey: sender.encapsulatedKey, ciphertext: fake)
    #expect(throws: BackupError.self) { try forged.open(with: .passphrase("correct horse battery")) }
    #expect(throws: BackupError.self) { try BackupFile.read(Data("hello".utf8)) }
}

@Test func attemptLimiter() {
    var l = AttemptLimiter()
    let now = Date()
    for _ in 0..<4 { l.recordFailure(now: now) }
    #expect(l.secondsLeft(now: now) == 0)
    l.recordFailure(now: now)
    #expect(l.secondsLeft(now: now) == 30)
    for _ in 0..<20 { l.recordFailure(now: now) }
    #expect(l.secondsLeft(now: now) == 900)
    l.reset()
    #expect(l.secondsLeft(now: now) == 0)
}

@Test func driveDetection() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("mjhome-\(UUID())")
    defer { try? FileManager.default.removeItem(at: home) }
    #expect(DriveFolder.detect(home: home).isEmpty)
    let drive = home.appendingPathComponent("Library/CloudStorage/GoogleDrive-a@b.c/My Drive")
    try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
    #expect(DriveFolder.detect(home: home).map(\.lastPathComponent) == ["My Drive"])
}

@Test func deletingAnAccountKeepsTheRecords() {
    var d = sample()
    let account = Account(title: "Salary account", bank: "HDFC Bank", last4: "4821")
    #expect(account.detail == "HDFC Bank, ending 4821")
    d.accounts = [account]
    d.jars[0].accountID = account.id
    d.entries[0].accountID = account.id
    d.expenses[0].accountID = account.id
    d.incomes = [Income(amount: 100, accountID: account.id)]
    #expect(d.recordCount(forAccount: account.id) == 3)
    d.deleteAccount(account.id)
    #expect(d.entries[0].accountID == nil && d.jars[0].accountID == nil && d.expenses[0].accountID == nil && d.incomes[0].accountID == nil)
    #expect(d.saved(in: d.jars[0].id) == 5_000_00 && d.incomes.count == 1)
}

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
}

private func analyticsSample() -> AppData {
    var d = AppData.starter()
    let jar = Jar(name: "Trip", goal: 1_000_00)
    let (food, rent) = (d.categories[0].id, d.categories[2].id)
    d.jars = [jar]
    d.incomes = [Income(amount: 1000_00, date: day(2026, 2, 1)), Income(amount: 800_00, date: day(2026, 1, 31))]
    d.expenses = [Expense(amount: 300_00, date: day(2026, 2, 3), categoryID: rent), Expense(amount: 100_00, date: day(2026, 2, 3), categoryID: food),
                  Expense(amount: 50_00, date: day(2026, 2, 20)), Expense(amount: 40_00, date: day(2026, 1, 2), categoryID: food),
                  Expense(amount: 500_00, date: day(2026, 1, 31), categoryID: food)]
    d.entries = [JarEntry(jarID: jar.id, amount: 200_00, kind: .custom, date: day(2026, 2, 5)),
                 JarEntry(jarID: jar.id, amount: 50_00, kind: .withdrawal, date: day(2026, 2, 6))]
    return d
}

@Test func monthTotals() {
    let d = analyticsSample()
    let feb = d.totals(inMonthOf: day(2026, 2, 10))
    #expect(feb.received == 1000_00 && feb.spent == 450_00 && feb.saved == 150_00 && feb.left == 400_00)
    let range = d.monthlyTotals(count: 3, endingAt: day(2026, 2, 10))
    #expect(range.map(\.spent) == [0, 540_00, 450_00])
    let sum = AppData.cumulative(range)
    #expect(sum.received == 1800_00 && sum.spent == 990_00 && sum.saved == 150_00)
    #expect(AppData.cumulative([]).spent == 0)
    let now = d.totalsTillNow()
    #expect(now.received == 1800_00 && now.spent == 990_00 && now.inJars == 150_00 && now.left == 660_00)
}

@Test func categoryAnalytics() {
    let d = analyticsSample()
    let feb = d.spendingByCategory(inMonthOf: day(2026, 2, 10))
    #expect(feb.map(\.amount) == [300_00, 100_00, 50_00] && feb[2].id == nil && feb[2].name == "Uncategorised")
    // Up to the 10th: the 20 February and 31 January expenses are left out.
    #expect(d.spent(inMonthOf: day(2026, 2, 1), throughDay: 10) == 400_00)
    #expect(d.spent(inMonthOf: day(2026, 1, 1), throughDay: 10) == 40_00)
    let grid = d.categoryGrid(count: 2, endingAt: day(2026, 2, 10))
    #expect(grid.first?.name == "Groceries" && grid.first?.amounts == [540_00, 100_00])
    let pace = d.dailyPace(inMonthOf: day(2026, 2, 1), throughDay: 28)
    #expect(pace.count == 28 && pace[1].total == 0 && pace[2].total == 400_00 && pace[27].total == 450_00)
}

@Test func compactMoney() {
    #expect([950_00, 12_000_00, 1_50_000_00, 2_00_00_000_00, 0].map(Money.compact) == ["₹950", "₹12K", "₹1.5L", "₹2Cr", "₹0"])
}

private func loan(rate: Int = 1200, tenure: Int = 12, start: Date = day(2026, 1, 20), dueDay: Int = 5) -> Loan {
    Loan(name: "Bike", provider: "Bajaj Finance", principal: 1_00_000_00, rate: rate, tenure: tenure, startDate: start, dueDay: dueDay)
}

@Test func emiSchedule() {
    // 1,00,000 at 12% for 12 months is the textbook 8,884.88.
    let l = loan(), s = l.schedule()
    #expect(l.emi == 8_885_00 && s.count == 12)
    #expect(s[0].interest == 1_000_00 && s[0].principal == 7_885_00 && s[0].balance == 92_115_00)
    #expect(s.reduce(0) { $0 + $1.principal } == l.principal && s.last?.balance == 0)
    #expect(s.dropLast().allSatisfy { $0.amount == l.emi } && abs(s[11].amount - l.emi) < 10_00)
    // No-cost EMI, where the rupees don't divide evenly.
    let free = loan(rate: 0, tenure: 7).schedule()
    #expect(free.allSatisfy { $0.interest == 0 } && free.reduce(0) { $0 + $1.amount } == 1_00_000_00)
    // 20-year home loan: 50 lakh at 8.5% is 43,391.
    var home = loan(rate: 850, tenure: 240); home.principal = 50_00_000_00
    #expect(home.emi == 43_391_00 && home.schedule().count == 240 && home.schedule().last!.balance == 0)

    var custom = loan(); custom.customEMI = 900_00
    #expect(custom.schedule().isEmpty && !custom.emiCoversLoan)
    custom.customEMI = 5_000_00
    #expect(!custom.emiCoversLoan)
    custom.customEMI = 8_900_00
    #expect(custom.emiCoversLoan && custom.schedule().reduce(0) { $0 + $1.principal } == custom.principal)
    #expect(["10.5", "0", "8.75%", "12"].map(Loan.parseRate) == [1050, 0, 875, 1200])
    #expect(["", "abc", "120", "-1", "1.234"].allSatisfy { Loan.parseRate($0) == nil })
    #expect([1050, 0, 875, 1200].map(Loan.formatRate) == ["10.5", "0", "8.75", "12"])
}

@Test func emiDueDates() {
    let c = Calendar.current
    let s = loan(start: day(2026, 12, 31), dueDay: 31).schedule()
    #expect(c.isDate(s[0].due, inSameDayAs: day(2027, 1, 31)) && c.isDate(s[1].due, inSameDayAs: day(2027, 2, 28)) && c.isDate(s[2].due, inSameDayAs: day(2027, 3, 31)))
    #expect(c.isDate(loan().schedule()[0].due, inSameDayAs: day(2026, 2, 5)))
}

@Test func payingAnEMI() throws {
    var d = AppData.starter()
    var l = loan(); l.paidBefore = 2
    d.loans = [l]
    let next = try #require(d.nextEMI(for: l))
    #expect(next.instalment.number == 3 && next.status(at: day(2026, 4, 1)) == .upcoming)
    #expect(next.status(at: day(2026, 4, 2)) == .dueSoon && next.status(at: day(2026, 4, 5)) == .dueSoon && next.status(at: day(2026, 4, 6)) == .overdue)
    let before = d.outstanding(for: l)
    let id = d.payEMI(next, amount: next.instalment.amount, date: day(2026, 4, 4), accountID: nil, reference: "4821")
    #expect(id != nil && d.expenses.count == 1 && d.expenses[0].note == "Bike EMI 3 of 12" && d.categoryName(d.expenses[0].categoryID) == "EMI")
    #expect(d.totals(inMonthOf: day(2026, 4, 1)).spent == 8_885_00 && d.outstanding(for: l) == before - next.instalment.principal)
    // A second click must not record it twice.
    #expect(d.payEMI(next, amount: 1, date: Date(), accountID: nil, reference: nil) == nil && d.expenses.count == 1)
    // Deleting the transaction makes the EMI due again.
    var undone = d; undone.expenses = []
    #expect(undone.nextEMI(for: l)?.instalment.number == 3)
    d.deleteLoan(l.id)
    #expect(d.expenses.count == 1 && d.expenses[0].emi == nil)
}

@Test func emiReminders() throws {
    var d = AppData.starter()
    d.loans = [loan()]
    let c = Calendar.current
    let first = try #require(d.emiReminders(after: day(2026, 1, 21)).first)
    #expect(first.fireDate == c.date(from: DateComponents(year: 2026, month: 2, day: 2, hour: 9)))
    #expect(d.emiReminders(after: day(2026, 1, 21)).count == 12)
    // Noon on the reminder day: that one has gone, March's is next.
    #expect(d.emiReminders(after: day(2026, 2, 2)).count == 11)
    d.payEMI(try #require(d.nextEMI(for: d.loans[0])), amount: 1, date: day(2026, 1, 22), accountID: nil, reference: nil)
    #expect(d.emiReminders(after: day(2026, 1, 22)).count == 11)
    #expect(d.emisNeedingAttention(at: day(2026, 3, 3)).map(\.instalment.number) == [2])
}

@Test func openingDataFromBeforeEMIs() throws {
    let data = sample()
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
    #expect(json.removeValue(forKey: "loans") != nil)
    let old = try JSONDecoder().decode(AppData.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(old == data && old.loans.isEmpty)
}
