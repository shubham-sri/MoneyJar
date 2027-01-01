import CryptoKit
import Foundation
import Network
import Testing
@testable import MoneyJarCore

private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + seconds) }

private extension SyncSnapshot {
    mutating func edit(_ seconds: Double, _ change: (inout AppData) -> Void) {
        var next = data
        change(&next)
        apply(next, now: at(seconds))
    }
}

/// A Mac and an iPhone that already match.
private func pair() -> (mac: SyncSnapshot, phone: SyncSnapshot) {
    var data = AppData.starter()
    data.jars = [Jar(name: "Goa", goal: 100_00)]
    data.expenses = [Expense(amount: 10_00, categoryID: data.categories[0].id)]
    return (SyncSnapshot(data: data), SyncSnapshot(data: data))
}

@Test func laterEditWinsWhicheverSideMerges() {
    var (mac, phone) = pair()
    mac.edit(10) { $0.jars[0].name = "Older" }
    phone.edit(20) { $0.jars[0].name = "Newer" }
    mac.edit(30) { $0.expenses.append(Expense(amount: 5_00)) }
    phone.edit(5) { $0.incomes.append(Income(amount: 7_00)) }
    let a = mac.merged(with: phone, now: at(40)), b = phone.merged(with: mac, now: at(40))
    #expect(a.data.jars[0].name == "Newer" && a.data.expenses.count == 2 && a.data.incomes.count == 1)
    #expect(a.digest == b.digest)
    #expect(a.merged(with: phone, now: at(50)) == a)
}

@Test func deletionsTravelAndLaterEditsBringBack() {
    var (mac, phone) = pair()
    mac.edit(10) { $0.expenses.removeAll() }
    #expect(phone.merged(with: mac, now: at(20)).data.expenses.isEmpty)
    phone.edit(15) { $0.expenses[0].amount = 99_00 }
    #expect(mac.merged(with: phone, now: at(20)).data.expenses.map(\.amount) == [99_00])
    // A deleted jar takes money added to it elsewhere with it, rather than leaving entries no screen shows.
    mac.edit(30) { $0.deleteJar($0.jars[0].id) }
    phone.edit(31) { $0.entries.append(JarEntry(jarID: $0.jars[0].id, amount: 1_00, kind: .custom)) }
    let merged = mac.merged(with: phone, now: at(40))
    #expect(merged.data.jars.isEmpty && merged.data.entries.isEmpty)
}

@Test func slowClockStillCountsAsLater() {
    var (mac, phone) = pair()
    mac.edit(1000) { $0.jars[0].name = "Mac" }
    phone = phone.merged(with: mac, now: at(0))
    // The iPhone's clock is behind, but this edit was made after seeing the Mac's.
    phone.edit(10) { $0.jars[0].name = "Phone" }
    #expect(mac.merged(with: phone, now: at(1010)).data.jars[0].name == "Phone")
}

@Test func separateStartsShareTheirCategories() {
    var mac = SyncSnapshot(data: .starter()), phone = SyncSnapshot(data: .starter())
    mac.edit(1) { $0.expenses = [Expense(amount: 1_00, categoryID: $0.categories[0].id)] }
    phone.edit(2) { $0.expenses = [Expense(amount: 2_00, categoryID: $0.categories[0].id)] }
    let merged = mac.merged(with: phone, now: at(3))
    #expect(merged.data.categories.map(\.name) == AppData.starter().categories.map(\.name))
    #expect(merged.data.expenses.count == 2 && merged.data.expenses.allSatisfy { merged.data.categoryName($0.categoryID) == "Groceries" })
    // The iPhone files something under its old category while the answer is on its way.
    phone.edit(4) { $0.expenses.append(Expense(amount: 3_00, categoryID: $0.categories[0].id)) }
    let after = phone.merged(with: merged, now: at(5))
    #expect(after.data.expenses.count == 3 && after.data.expenses.allSatisfy { after.data.categoryName($0.categoryID) == "Groceries" })
}

@Test func sameEMIPaidOnBothKeepsOneLink() {
    var (mac, phone) = pair()
    let loan = Loan(provider: "Bank", principal: 1200_00, rate: 0, tenure: 12, startDate: at(0), dueDay: 5)
    mac.edit(1) { $0.loans = [loan] }
    phone = phone.merged(with: mac, now: at(2))
    for side in [\(mac: SyncSnapshot, phone: SyncSnapshot).mac, \.phone] {
        var both = (mac: mac, phone: phone)
        both[keyPath: side].edit(3) { $0.payEMI($0.nextEMI(for: loan)!, amount: 100_00, date: at(3), accountID: nil, reference: nil) }
        (mac, phone) = both
    }
    let merged = mac.merged(with: phone, now: at(4))
    #expect(merged.data.expenses.filter { $0.emi != nil }.count == 1 && merged.data.expenses.count == 3)
    #expect(merged.data.nextEMI(for: loan)?.instalment.number == 2)
    #expect(merged.data.categories.filter { $0.name == "EMI" }.count == 1)
}

@Test func recurringPaymentPaidOnBothKeepsOneLink() {
    var (mac, phone) = pair()
    let rent = Recurring(name: "Rent", amount: 100_00, firstDue: at(0), categoryID: mac.data.categories[0].id)
    mac.edit(1) { $0.recurring = [rent] }
    phone = phone.merged(with: mac, now: at(2))
    mac.edit(3) { $0.payRecurring($0.nextDue(for: rent), amount: 100_00, date: at(3), accountID: nil, reference: nil) }
    phone.edit(3) { $0.payRecurring($0.nextDue(for: rent), amount: 100_00, date: at(3), accountID: nil, reference: nil) }
    let merged = mac.merged(with: phone, now: at(4))
    #expect(merged.data.expenses.filter { $0.recurring != nil }.count == 1 && merged.data.expenses.count == 3)
    #expect(merged.data.nextDue(for: rent).number == 2 && merged.digest == phone.merged(with: mac, now: at(4)).digest)
    // Deleted on one side, paid on the other: the expense stays, without the link.
    mac = merged; phone = merged
    mac.edit(10) { $0.deleteRecurring(rent.id) }
    phone.edit(11) { $0.payRecurring($0.nextDue(for: rent), amount: 100_00, date: at(11), accountID: nil, reference: nil) }
    let after = mac.merged(with: phone, now: at(12))
    #expect(after.data.recurring.isEmpty && after.data.expenses.count == 4 && after.data.expenses.allSatisfy { $0.recurring == nil })
}

@Test func sameDeletionNotedDifferentlySettles() {
    var (mac, phone) = pair()
    let gone = UUID().uuidString, kept = mac.data.categories[0].id
    mac.stamps[gone] = Stamp(time: 5, deleted: true, replacedBy: kept)
    phone.stamps[gone] = Stamp(time: 5, deleted: true)
    let a = mac.merged(with: phone, now: at(1)), b = phone.merged(with: mac, now: at(1))
    #expect(a.digest == b.digest && a.stamps[gone]?.replacedBy == kept && b.stamps[gone]?.replacedBy == kept)
}

/// Random edits on three devices, syncing in random order, always end with everyone holding the same sound data.
@Test func randomEditsAlwaysConverge() {
    for seed in 0..<150 {
        var dice = Dice(state: UInt64(seed)), clock = 0.0
        var devices = (0..<3).map { _ in SyncSnapshot(data: .starter()) }
        for _ in 0..<40 {
            clock += 1
            let i = Int.random(in: 0..<3, using: &dice), skew = Double(i) * 50
            switch Int.random(in: 0..<16, using: &dice) {
            case 0: devices[i].edit(clock + skew) { d in var j = Jar(name: "J", goal: 1); j.bankID = d.accounts.last?.id; d.jars.append(j) }
            case 1: devices[i].edit(clock + skew) { d in if let j = d.jars.randomElement(using: &dice) { d.entries.append(JarEntry(jarID: j.id, amount: 1, kind: .custom, accountID: d.accounts.first?.id)) } }
            case 2: devices[i].edit(clock + skew) { d in d.expenses.append(Expense(amount: 1, categoryID: d.categories.randomElement(using: &dice)?.id, accountID: d.accounts.last?.id)) }
            case 3: devices[i].edit(clock + skew) { d in if let e = d.expenses.indices.randomElement(using: &dice) { d.expenses[e].amount += Int.random(in: 1...9, using: &dice) } }
            case 4: devices[i].edit(clock + skew) { d in if let j = d.jars.randomElement(using: &dice) { d.deleteJar(j.id) } }
            case 5: devices[i].edit(clock + skew) { d in if let c = d.categories.randomElement(using: &dice) { d.deleteCategory(c.id) } }
            case 6: devices[i].edit(clock + skew) { d in _ = AppData.addName(["Rent", "Pets", "EMI"].randomElement(using: &dice)!, to: &d.categories) }
            case 7: devices[i].edit(clock + skew) { d in d.accounts.append(Account(title: "A", bank: "B")) }
            case 8: devices[i].edit(clock + skew) { d in if let a = d.accounts.randomElement(using: &dice) { d.deleteAccount(a.id) } }
            case 9: devices[i].edit(clock + skew) { d in d.recurring.append(Recurring(name: "R", amount: 1, firstDue: at(0), categoryID: d.categories.last?.id, accountID: d.accounts.last?.id)) }
            case 10: devices[i].edit(clock + skew) { d in if let r = d.recurring.randomElement(using: &dice) { d.payRecurring(d.nextDue(for: r), amount: 1, date: at(0), accountID: nil, reference: nil) } }
            case 11: devices[i].edit(clock + skew) { d in if let r = d.recurring.randomElement(using: &dice) { if Bool.random(using: &dice) { d.skipRecurring(d.nextDue(for: r)) } else { d.deleteRecurring(r.id) } } }
            case 12: devices[i].edit(clock + skew) { d in d.transfers.append(Transfer(amount: 1, date: at(0), fromID: d.accounts.first?.id, toID: d.accounts.last?.id)) }
            default:
                let j = (i + Int.random(in: 1...2, using: &dice)) % 3
                devices[j] = devices[j].merged(with: devices[i], now: at(clock))
                devices[i] = devices[i].merged(with: devices[j], now: at(clock))
            }
        }
        for _ in 0..<3 { for (i, j) in [(0, 1), (1, 2), (2, 0)] {
            clock += 1
            devices[j] = devices[j].merged(with: devices[i], now: at(clock))
            devices[i] = devices[i].merged(with: devices[j], now: at(clock))
        } }
        #expect(Set(devices.map(\.digest)).count == 1, "seed \(seed)")
        let d = devices[0].data
        let names = d.categories.map { $0.name.lowercased() }, ids = Set((d.categories + d.incomeSources).map(\.id) + d.accounts.map(\.id) + d.jars.map(\.id))
        #expect(Set(names).count == names.count, "seed \(seed)")
        #expect(d.expenses.allSatisfy { ($0.categoryID.map(ids.contains) ?? true) && ($0.accountID.map(ids.contains) ?? true) }, "seed \(seed)")
        #expect(d.entries.allSatisfy { ids.contains($0.jarID) }, "seed \(seed)")
        #expect(d.recurring.allSatisfy { ($0.categoryID.map(ids.contains) ?? true) && ($0.accountID.map(ids.contains) ?? true) }, "seed \(seed)")
        #expect(d.jars.allSatisfy { $0.bankID.map(ids.contains) ?? true }, "seed \(seed)")
        #expect(d.transfers.allSatisfy { ($0.fromID.map(ids.contains) ?? true) && ($0.toID.map(ids.contains) ?? true) }, "seed \(seed)")
        let links = d.expenses.compactMap(\.recurring)
        #expect(Set(links).count == links.count && links.allSatisfy { l in d.recurring.contains { $0.id == l.recurringID } }, "seed \(seed)")
    }
}

@Test func connectingAgainKeepsEMIsHidden() throws {
    var state = SyncState()
    let id = UUID(), loan = UUID(), key = KeyDerivation.randomBytes(32)
    state.add(SyncPeer(id: id, name: "Phone", key: key, hiddenEMIs: .init(loans: [loan])))
    state.add(SyncPeer(id: id, name: "Phone", key: key))
    #expect(state.peers.count == 1 && state.peers[0].hiddenEMIs == .init(loans: [loan]))
    state.add(SyncPeer(id: id, name: "Phone", key: key, hiddenEMIs: .init(all: true)))
    #expect(state.peers[0].hiddenEMIs == .init(all: true, loans: [loan]))
    #expect(try JSONDecoder().decode(SyncState.self, from: JSONEncoder().encode(state)) == state)
}

/// Saved by the version that could only hide all of them.
@Test func hidingAllEMIsSurvivesUpdating() throws {
    var state = SyncState()
    state.hiddenEMIs.all = true
    state.add(SyncPeer(id: UUID(), name: "Phone", key: KeyDerivation.randomBytes(32), hiddenEMIs: .init(all: true)))
    let saved = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
    #expect(saved.components(separatedBy: "\"hidesEMIs\":true").count == 3 && !saved.contains("hiddenLoans"))
    #expect(try JSONDecoder().decode(SyncState.self, from: Data(saved.utf8)).peers[0].hiddenEMIs.all)
}

@Test func connectionCodeRoundTrip() throws {
    let address = SyncAddress(publicKey: KeyDerivation.randomBytes(32), service: "MoneyJar-AB12", hosts: ["192.168.1.4", "10.0.0.2"], port: 51_827)
    let link = PairingLink(macName: "Asha's Mac & more", token: "tok-_en", address: address)
    #expect(try PairingLink(link.text) == link)
    let offer = PairingOffer.key()
    #expect(!link.text.contains(offer.secret) && offer.accepts(offer.secret.lowercased().replacingOccurrences(of: "-", with: " ")))
    #expect(!offer.accepts("") && PairingOffer.password("short") == nil)
    for bad in ["", "upi://pay?pa=a@b", "moneyjar://pair?v=1", "moneyjar://pair?v=1&k=AAAA&t=x&s=y&p=1", "https://example.com"] {
        #expect(throws: SyncError.badCode, "\(bad)") { try PairingLink(bad) }
    }
    #expect(throws: SyncError.newerVersion) { try PairingLink("moneyjar://pair?v=2") }
}

@Test func channelRefusesTamperingReplayAndWrongKeys() throws {
    let mac = Curve25519.KeyAgreement.PrivateKey(), up = Curve25519.KeyAgreement.PrivateKey(), down = Curve25519.KeyAgreement.PrivateKey()
    let shared = KeyDerivation.randomBytes(32), transcript = Data("hello".utf8)
    func client(mac key: Data, _ shared: Data?, _ transcript: Data) throws -> SecureChannel {
        try .client(ephemeral: up, mac: key, macEphemeral: down.publicKey.rawRepresentation, shared: shared, transcript: transcript)
    }
    func server() throws -> SecureChannel {
        try .server(ephemeral: down, identity: mac, clientEphemeral: up.publicKey.rawRepresentation, shared: shared, transcript: transcript)
    }
    let macKey = mac.publicKey.rawRepresentation
    var a = try client(mac: macKey, shared, transcript), b = try server()
    let first = try a.seal(Data("one".utf8)), second = try a.seal(Data("two".utf8))
    #expect(throws: SyncError.insecure) { try b.open(second) }
    #expect(try b.open(first) == Data("one".utf8))
    #expect(throws: SyncError.insecure) { try b.open(first) }
    var bent = second
    bent[0] ^= 1
    #expect(throws: SyncError.insecure) { try b.open(bent) }
    #expect(try b.open(second) == Data("two".utf8))
    // A message can't be bounced back to its sender.
    #expect(throws: SyncError.insecure) { try a.open(first) }

    var impostors = [try client(mac: macKey, KeyDerivation.randomBytes(32), transcript), try client(mac: macKey, nil, transcript),
                     try client(mac: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation, shared, transcript),
                     try client(mac: macKey, shared, Data("other".utf8))]
    for i in impostors.indices {
        let sealed = try impostors[i].seal(Data("hi".utf8))
        var fresh = try server()
        #expect(throws: SyncError.insecure) { try fresh.open(sealed) }
    }
}

/// A real server on this machine, reached over loopback.
@MainActor
private final class TestMac {
    var state = SyncState()
    var data = pair().mac
    var saves = true
    var server: SyncServer!

    init() async throws {
        server = SyncServer(macName: "Test Mac", preferredPort: 0, host: .init(
            state: { [unowned self] in state }, snapshot: { [unowned self] in data },
            connected: { [unowned self] in state.add($0); return true },
            merged: { [unowned self] merged, _ in if saves { data = merged }; return saves }, checked: { _ in }, offerChanged: {}))
        server.start()
        for _ in 0..<100 where server.port == nil { try await Task.sleep(for: .milliseconds(20)) }
        _ = try #require(server.port)
    }

    func link(_ offer: PairingOffer) throws -> PairingLink {
        server.begin(offer)
        let link = try #require(server.link)
        var address = link.address
        address.hosts = ["127.0.0.1"]
        return PairingLink(macName: link.macName, token: link.token, address: address)
    }
}

private func failure(_ work: () async throws -> Void) async -> SyncError? {
    do { try await work(); return nil } catch { return error as? SyncError }
}

@Test @MainActor func pairingNeedsTheSecretAndWorksOnce() async throws {
    let mac = try await TestMac()
    defer { mac.server.stop() }
    let link = try mac.link(.password("correct horse")!), device = UUID()
    func attempt(_ secret: String) async -> SyncError? {
        await failure { _ = try await SyncClient.pair(link, secret: secret, device: device, deviceName: "Phone") }
    }
    #expect(await attempt("wrong horse") == .wrongSecret(triesLeft: 4))
    #expect(mac.state.peers.isEmpty)
    #expect(await attempt("correct horse") == nil)
    #expect(mac.state.peers.map(\.id) == [device])
    #expect(await attempt("correct horse") == .expiredCode)

    let second = try mac.link(.key())
    for _ in 0..<4 { _ = await failure { _ = try await SyncClient.pair(second, secret: "nope", device: device, deviceName: "") } }
    #expect(await failure { _ = try await SyncClient.pair(second, secret: "nope", device: device, deviceName: "") } == .expiredCode)
    // Even the right key is too late after five wrong ones.
    let right = try #require(mac.server.offer).secret
    #expect(await failure { _ = try await SyncClient.pair(second, secret: right, device: device, deviceName: "") } == .expiredCode)
    let old = try mac.link(.password("correct horse", now: Date(timeIntervalSinceNow: -301))!)
    #expect(await failure { _ = try await SyncClient.pair(old, secret: "correct horse", device: device, deviceName: "") } == .expiredCode)
}

@Test @MainActor func syncingOverTheNetwork() async throws {
    let mac = try await TestMac()
    defer { mac.server.stop() }
    let offer = PairingOffer.key(), device = UUID()
    let peer = try await SyncClient.pair(mac.link(offer), secret: offer.secret, device: device, deviceName: "Phone")
    var phone = SyncSnapshot(data: .starter())
    var next = phone.data
    // Big enough to need many network packets.
    next.expenses = (0..<5000).map { Expense(amount: $0 + 1, note: "Phone \($0)") }
    phone.apply(next)
    phone = try #require(try await SyncClient.sync(phone, with: peer, device: device).snapshot)
    #expect(phone.digest == mac.data.digest && mac.data.data.expenses.count == 5001 && phone.data.jars.count == 1)
    #expect(try await SyncClient.sync(phone, with: peer, device: device).snapshot == nil)

    // Hiding EMIs is only told to the iPhone; the data stays the same.
    #expect(try await SyncClient.sync(phone, with: peer, device: device).hidden.isEmpty)
    mac.state.peers[0].hiddenEMIs.all = true
    let told = try await SyncClient.sync(phone, with: peer, device: device)
    #expect(told.hidden.all && told.snapshot == nil)
    next = phone.data
    next.loans = [Loan(provider: "Bank", principal: 1200_00, rate: 0, tenure: 12, startDate: at(0), dueDay: 5)]
    phone.apply(next)
    let sentBack = try await SyncClient.sync(phone, with: peer, device: device)
    #expect(sentBack.hidden.all && sentBack.snapshot?.data.loans == next.loans && mac.data.data.loans == next.loans)

    let before = mac.data
    var changed = phone.data
    changed.jars[0].name = "Renamed"
    phone.apply(changed)
    mac.saves = false
    #expect(await failure { _ = try await SyncClient.sync(phone, with: peer, device: device) } == .notSaved)
    mac.saves = true
    var future = phone
    changed.jars[0].name = "From 2100"
    future.apply(changed, now: Date(timeIntervalSinceNow: 2_000_000_000))
    #expect(await failure { _ = try await SyncClient.sync(future, with: peer, device: device) } == .wrongClock)

    // Knowing a device's ID isn't enough without its key, and neither is pretending to be the Mac.
    let impostor = SyncPeer(id: peer.id, name: "", key: KeyDerivation.randomBytes(32), address: peer.address)
    #expect(await failure { _ = try await SyncClient.sync(phone, with: impostor, device: device) } != nil)
    var elsewhere = peer
    elsewhere.address?.publicKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
    #expect(await failure { _ = try await SyncClient.sync(phone, with: elsewhere, device: device) } != nil)
    #expect(await failure { _ = try await SyncClient.sync(phone, with: peer, device: UUID()) } == .notConnected)
    #expect(mac.data == before)
    mac.state.peers = []
    #expect(await failure { _ = try await SyncClient.sync(phone, with: peer, device: device) } == .notConnected)
}

@Test @MainActor func garbageDoesNotStopTheServer() async throws {
    let mac = try await TestMac()
    defer { mac.server.stop() }
    let port = NWEndpoint.Port(rawValue: try #require(mac.server.port))!
    for junk in [Data("GET / HTTP/1.1\r\n\r\n".utf8), Data([0, 0, 0, 0]), Data([255, 255, 255, 255, 1]), Data([0, 0, 0, 2, 123, 125]), Data()] {
        let raw = SyncConnection(NWConnection(host: "127.0.0.1", port: port, using: SyncConnection.parameters))
        try await raw.open(within: 3)
        if !junk.isEmpty { try await raw.sendRaw(junk) }
        raw.close()
    }
    let offer = PairingOffer.key()
    _ = try await SyncClient.pair(mac.link(offer), secret: offer.secret, device: UUID(), deviceName: "Phone")
    #expect(mac.state.peers.count == 1)
}

@Test func vaultFromBeforeSyncingOpens() throws {
    var contents = VaultContents()
    #expect(contents.sync == nil)
    let old = try JSONEncoder().encode(contents)
    #expect(!String(decoding: old, as: UTF8.self).contains("\"sync\""))
    #expect(try JSONDecoder().decode(VaultContents.self, from: old) == contents)
    contents.sync = SyncState()
    #expect(try JSONDecoder().decode(VaultContents.self, from: JSONEncoder().encode(contents)) == contents)
}
