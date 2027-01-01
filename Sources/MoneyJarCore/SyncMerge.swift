import CryptoKit
import Foundation

/// When a record last changed, or that it was deleted. Kept apart from the records, so the models stay plain.
public struct Stamp: Codable, Equatable {
    /// Milliseconds since 1970, always later than every stamp this device had seen before.
    public var time: Int64
    public var deleted: Bool?
    /// The record that took over from a deleted one, when two devices had the same category name.
    public var replacedBy: UUID?

    static let unknown = Stamp(time: 0)

    /// Which of two deletions to keep. At the same moment, the one naming a replacement wins, so both devices keep the same one.
    func wins(over other: Stamp) -> Bool {
        (time, replacedBy?.uuidString ?? "") > (other.time, other.replacedBy?.uuidString ?? "")
    }
}

/// Everything one device sends another.
public struct SyncSnapshot: Codable, Equatable {
    public var data: AppData
    /// By record ID. Records from before syncing existed have no stamp and count as the oldest.
    public var stamps: [String: Stamp]

    public init(data: AppData, stamps: [String: Stamp] = [:]) {
        self.data = data
        self.stamps = stamps
    }

    // MARK: Recording changes

    static func milliseconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

    private func nextTime(_ now: Date) -> Int64 { max(Self.milliseconds(now), (stamps.values.map(\.time).max() ?? 0) + 1) }

    /// Replaces the data, noting what was added, changed or deleted.
    public mutating func apply(_ next: AppData, now: Date = Date()) {
        let time = nextTime(now)
        for list in RecordList.all {
            let changes = list.changes(data, next)
            for id in changes.written { stamps[id.uuidString] = Stamp(time: time) }
            for id in changes.removed { stamps[id.uuidString] = Stamp(time: time, deleted: true) }
        }
        data = next
    }

    // MARK: Merging

    /// Keeps the newest version of every record. Gives the same records whichever side goes first.
    public func merged(with other: SyncSnapshot, now: Date = Date()) -> SyncSnapshot {
        var result = self
        for list in RecordList.all { list.merge(self, other, &result) }
        result.repair(now: now)
        return result
    }

    /// Two sound snapshots can still disagree once combined: the same category added on both devices,
    /// or money put in a jar the other device deleted.
    private mutating func repair(now: Date) {
        var next = data
        var replaced: [String: UUID] = [:]
        Self.joinSameNames(&next.categories, &replaced)
        Self.joinSameNames(&next.incomeSources, &replaced)

        let live = Set(next.jars.map(\.id) + next.accounts.map(\.id) + next.categories.map(\.id) + next.incomeSources.map(\.id) + next.loans.map(\.id)
            + next.recurring.map(\.id))
        func resolve(_ id: UUID?) -> UUID? {
            var id = id
            for _ in 0..<8 {
                guard let current = id else { return nil }
                if live.contains(current) { return current }
                id = replaced[current.uuidString] ?? stamps[current.uuidString]?.replacedBy
            }
            return nil
        }
        next.entries.removeAll { !live.contains($0.jarID) }
        for i in next.entries.indices { next.entries[i].accountID = resolve(next.entries[i].accountID) }
        for i in next.jars.indices {
            next.jars[i].accountID = resolve(next.jars[i].accountID)
            next.jars[i].bankID = resolve(next.jars[i].bankID)
        }
        for i in next.loans.indices { next.loans[i].accountID = resolve(next.loans[i].accountID) }
        for i in next.transfers.indices {
            next.transfers[i].fromID = resolve(next.transfers[i].fromID)
            next.transfers[i].toID = resolve(next.transfers[i].toID)
        }
        for i in next.recurring.indices {
            next.recurring[i].accountID = resolve(next.recurring[i].accountID)
            next.recurring[i].categoryID = resolve(next.recurring[i].categoryID)
        }
        for i in next.incomes.indices {
            next.incomes[i].accountID = resolve(next.incomes[i].accountID)
            next.incomes[i].sourceID = resolve(next.incomes[i].sourceID)
        }
        // Something marked as paid on both devices: one payment keeps the link, the other stays as an ordinary expense.
        var payment: [AnyHashable: UUID] = [:]
        for expense in next.expenses {
            for link in [expense.emi.map(AnyHashable.init), expense.recurring.map(AnyHashable.init)].compactMap({ $0 }) {
                payment[link] = payment[link].map { $0.uuidString < expense.id.uuidString ? $0 : expense.id } ?? expense.id
            }
        }
        for i in next.expenses.indices {
            next.expenses[i].accountID = resolve(next.expenses[i].accountID)
            next.expenses[i].categoryID = resolve(next.expenses[i].categoryID)
            if let link = next.expenses[i].emi, !live.contains(link.loanID) || payment[link] != next.expenses[i].id { next.expenses[i].emi = nil }
            if let link = next.expenses[i].recurring, !live.contains(link.recurringID) || payment[link] != next.expenses[i].id { next.expenses[i].recurring = nil }
        }
        guard next != data else { return }
        apply(next, now: now)
        for (old, new) in replaced { stamps[old]?.replacedBy = new }
    }

    private static func joinSameNames(_ items: inout [NamedItem], _ replaced: inout [String: UUID]) {
        let groups = Dictionary(grouping: items) {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        }
        for group in groups.values where group.count > 1 {
            let keep = group.min { $0.id.uuidString < $1.id.uuidString }!
            let first = items.firstIndex { item in group.contains { $0.id == item.id } }!
            for item in group where item.id != keep.id { replaced[item.id.uuidString] = keep.id }
            items[first] = keep
            var seen = false
            items.removeAll { item in
                guard group.contains(where: { $0.id == item.id }) else { return false }
                defer { seen = true }
                return seen
            }
        }
    }

    // MARK: Checking

    /// Equal on two devices exactly when they hold the same records, whatever order they're in.
    public var digest: Data {
        var hash = SHA256()
        for list in RecordList.all { hash.update(data: list.canonical(data)) }
        for (id, stamp) in stamps.sorted(by: { $0.key < $1.key }) {
            hash.update(data: Data("\(id)|\(stamp.time)|\(stamp.deleted == true)|\(stamp.replacedBy?.uuidString ?? "")\n".utf8))
        }
        return Data(hash.finalize())
    }

    /// A stamp far in the future would beat every later edit, so a wrong clock is refused rather than merged.
    func hasPlausibleTimes(now: Date = Date()) -> Bool {
        let limit = Self.milliseconds(now) + 86_400_000
        return stamps.values.allSatisfy { (0...limit).contains($0.time) }
    }

    /// How many records differ between two versions of the data.
    public static func changeCount(_ old: AppData, _ new: AppData) -> Int {
        RecordList.all.reduce(0) {
            let changes = $1.changes(old, new)
            return $0 + changes.written.count + changes.removed.count
        }
    }
}

/// The same few operations for each list in `AppData`.
private struct RecordList {
    let changes: (AppData, AppData) -> (written: [UUID], removed: [UUID])
    let merge: (SyncSnapshot, SyncSnapshot, inout SyncSnapshot) -> Void
    let canonical: (AppData) -> Data

    static let all = [
        make(\.jars), make(\.entries), make(\.expenses), make(\.incomes),
        make(\.accounts), make(\.incomeSources), make(\.categories), make(\.loans), make(\.recurring), make(\.transfers),
    ]

    private static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)) ?? Data()
    }

    private static func byID<T: Identifiable>(_ list: [T]) -> [UUID: T] where T.ID == UUID {
        Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func make<T: Codable & Hashable & Identifiable>(_ path: WritableKeyPath<AppData, [T]>) -> RecordList where T.ID == UUID {
        RecordList(
            changes: { old, new in
                let before = byID(old[keyPath: path]), after = byID(new[keyPath: path])
                return (after.filter { before[$0.key] != $0.value }.map(\.key), before.keys.filter { after[$0] == nil })
            },
            merge: { a, b, result in
                let mine = byID(a.data[keyPath: path]), theirs = byID(b.data[keyPath: path])
                var seen = Set<UUID>()
                result.data[keyPath: path] = (a.data[keyPath: path] + b.data[keyPath: path]).compactMap { record in
                    let id = record.id, key = id.uuidString
                    guard seen.insert(id).inserted else { return nil }
                    // No record and no stamp means that device has never heard of it.
                    let left = a.stamps[key] ?? (mine[id] == nil ? nil : .unknown)
                    let right = b.stamps[key] ?? (theirs[id] == nil ? nil : .unknown)
                    let useMine: Bool
                    switch (left, right) {
                    case (nil, _): useMine = false
                    case (_, nil): useMine = true
                    case let (left?, right?) where left.time != right.time: useMine = left.time > right.time
                    default:
                        // The same moment on both: any rule will do, as long as both devices pick the same record.
                        if mine[id] == nil || theirs[id] == nil { useMine = mine[id] != nil } else {
                            useMine = !encode(mine[id]).lexicographicallyPrecedes(encode(theirs[id]))
                        }
                    }
                    let stamp = (useMine ? left : right) ?? .unknown
                    result.stamps[key] = stamp == .unknown ? nil : stamp
                    return stamp.deleted == true ? nil : (useMine ? mine[id] : theirs[id])
                }
                // Deletions of records that neither side holds any more.
                for (key, stamp) in b.stamps where stamp.deleted == true && stamp.wins(over: result.stamps[key] ?? Stamp(time: -1)) {
                    guard let id = UUID(uuidString: key), !seen.contains(id) else { continue }
                    result.stamps[key] = stamp
                }
            },
            canonical: { encode($0[keyPath: path].sorted { $0.id.uuidString < $1.id.uuidString }) })
    }
}
