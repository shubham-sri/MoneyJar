package moneyjar.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import java.security.MessageDigest
import java.text.Normalizer
import java.util.Locale

/** When a record last changed, or that it was deleted. */
@Serializable
data class Stamp(
    /** Milliseconds since 1970, always later than every stamp this device had seen before. */
    val time: Long, val deleted: Boolean? = null,
    /** The record that took over from a deleted one, when two devices had the same category name. */
    val replacedBy: ID? = null,
) {
    /** Which of two deletions to keep. At the same moment, the one naming a replacement wins, so both devices keep the same one. */
    fun wins(other: Stamp) = if (time != other.time) time > other.time else (replacedBy ?: "") > (other.replacedBy ?: "")
    companion object { val unknown = Stamp(0) }
}

/** Everything one device sends another. The rules here must stay the same as in SyncMerge.swift, or two devices would never agree. */
@Serializable
data class SyncSnapshot(val data: AppData, val stamps: Map<String, Stamp> = emptyMap()) {

    /** Replaces the data, noting what was added, changed or deleted. */
    fun applying(next: AppData, now: Long = System.currentTimeMillis()): SyncSnapshot {
        val time = maxOf(now, (stamps.values.maxOfOrNull { it.time } ?: 0) + 1)
        val stamps = HashMap(stamps)
        for (list in RecordList.all) {
            val (written, removed) = list.changes(data, next)
            written.forEach { stamps[it] = Stamp(time) }
            removed.forEach { stamps[it] = Stamp(time, deleted = true) }
        }
        return SyncSnapshot(next, stamps)
    }

    /** Keeps the newest version of every record. Gives the same records whichever side goes first. */
    fun merged(other: SyncSnapshot, now: Long = System.currentTimeMillis()): SyncSnapshot {
        val stamps = HashMap(stamps)
        var data = data
        for (list in RecordList.all) data = list.merge(this, other, data, stamps)
        return SyncSnapshot(data, stamps).repaired(now)
    }

    /** Two sound snapshots can still disagree once combined: the same category added on both devices, or money put in a jar the other deleted. */
    private fun repaired(now: Long): SyncSnapshot {
        val replaced = HashMap<ID, ID>()
        val categories = joinSameNames(data.categories, replaced)
        val sources = joinSameNames(data.incomeSources, replaced)
        val live = HashSet<ID>()
        for (list in listOf(data.jars, data.accounts, categories, sources, data.loans, data.recurring)) list.mapTo(live) { it.id }
        fun resolve(start: ID?): ID? {
            var id = start
            repeat(8) {
                val current = id ?: return null
                if (current in live) return current
                id = replaced[current] ?: stamps[current]?.replacedBy
            }
            return null
        }
        // Something marked as paid on both devices: one payment keeps the link, the other stays as an ordinary expense.
        val payment = HashMap<Any, ID>()
        for (e in data.expenses) for (link in listOfNotNull<Any>(e.emi, e.recurring)) payment[link] = payment[link]?.let { minOf(it, e.id) } ?: e.id
        val next = data.copy(
            categories = categories, incomeSources = sources,
            entries = data.entries.filter { it.jarID in live }.map { it.copy(accountID = resolve(it.accountID)) },
            jars = data.jars.map { it.copy(accountID = resolve(it.accountID), bankID = resolve(it.bankID)) },
            loans = data.loans.map { it.copy(accountID = resolve(it.accountID)) },
            transfers = data.transfers.map { it.copy(fromID = resolve(it.fromID), toID = resolve(it.toID)) },
            recurring = data.recurring.map { it.copy(accountID = resolve(it.accountID), categoryID = resolve(it.categoryID)) },
            incomes = data.incomes.map { it.copy(accountID = resolve(it.accountID), sourceID = resolve(it.sourceID)) },
            expenses = data.expenses.map { e ->
                e.copy(accountID = resolve(e.accountID), categoryID = resolve(e.categoryID),
                       emi = e.emi?.takeIf { it.loanID in live && payment[it] == e.id },
                       recurring = e.recurring?.takeIf { it.recurringID in live && payment[it] == e.id })
            })
        if (next == data) return this
        val result = applying(next, now)
        return result.copy(stamps = result.stamps.mapValues { (id, stamp) -> replaced[id]?.let { stamp.copy(replacedBy = it) } ?: stamp })
    }

    private fun joinSameNames(items: List<NamedItem>, replaced: HashMap<ID, ID>): List<NamedItem> {
        val groups = items.groupBy { Normalizer.normalize(it.name.trim(), Normalizer.Form.NFC).lowercase(Locale.ROOT) }.values
        // Groups keep the order in which their first item appears, which is the place the kept one takes.
        return groups.map { group ->
            val keep = group.minBy { it.id }
            for (item in group) if (item.id != keep.id) replaced[item.id] = keep.id
            keep
        }
    }

    /** Equal on two devices exactly when they hold the same records, whatever order they're in. */
    val digest: ByteArray get() {
        val hash = MessageDigest.getInstance("SHA-256")
        for (list in RecordList.all) hash.update(list.canonical(data))
        for ((id, stamp) in stamps.entries.sortedBy { it.key }) {
            hash.update("$id|${stamp.time}|${stamp.deleted == true}|${stamp.replacedBy ?: ""}\n".encodeToByteArray())
        }
        return hash.digest()
    }

    /** A stamp far in the future would beat every later edit, so a wrong clock is refused rather than merged. */
    fun hasPlausibleTimes(now: Long = System.currentTimeMillis()) = stamps.values.all { it.time in 0..now + 86_400_000 }

    companion object {
        /** How many records differ between two versions of the data. */
        fun changeCount(old: AppData, new: AppData) = RecordList.all.sumOf { list -> list.changes(old, new).let { it.first.size + it.second.size } }
    }
}

/** The same few operations for each list in `AppData`. */
private class RecordList<T : Record>(val serializer: KSerializer<T>, val get: (AppData) -> List<T>, val set: (AppData, List<T>) -> AppData) {
    private fun byID(list: List<T>) = HashMap<ID, T>().also { map -> list.forEach { map.putIfAbsent(it.id, it) } }

    fun changes(old: AppData, new: AppData): Pair<List<ID>, List<ID>> {
        val before = byID(get(old)); val after = byID(get(new))
        return after.filter { before[it.key] != it.value }.map { it.key } to before.keys.filter { it !in after }
    }

    fun merge(a: SyncSnapshot, b: SyncSnapshot, into: AppData, stamps: HashMap<String, Stamp>): AppData {
        val mine = byID(get(a.data)); val theirs = byID(get(b.data))
        val seen = HashSet<ID>()
        val merged = (get(a.data) + get(b.data)).mapNotNull { record ->
            val id = record.id
            if (!seen.add(id)) return@mapNotNull null
            // No record and no stamp means that device has never heard of it.
            val left = a.stamps[id] ?: if (id in mine) Stamp.unknown else null
            val right = b.stamps[id] ?: if (id in theirs) Stamp.unknown else null
            val useMine = when {
                left == null -> false
                right == null -> true
                left.time != right.time -> left.time > right.time
                // The same moment on both: any rule will do, as long as both devices pick the same record.
                id !in mine || id !in theirs -> id in mine
                else -> compare(SwiftJson.encode(serializer, mine.getValue(id)), SwiftJson.encode(serializer, theirs.getValue(id))) >= 0
            }
            val stamp = (if (useMine) left else right) ?: Stamp.unknown
            if (stamp == Stamp.unknown) stamps.remove(id) else stamps[id] = stamp
            if (stamp.deleted == true) null else if (useMine) mine[id] else theirs[id]
        }
        // Deletions of records that neither side holds any more.
        for ((id, stamp) in b.stamps) if (stamp.deleted == true && id !in seen && stamp.wins(stamps[id] ?: Stamp(-1))) stamps[id] = stamp
        return set(into, merged)
    }

    private fun compare(a: ByteArray, b: ByteArray): Int {
        for (i in 0 until minOf(a.size, b.size)) if (a[i] != b[i]) return (a[i].toInt() and 255) - (b[i].toInt() and 255)
        return a.size - b.size
    }

    fun canonical(data: AppData) = SwiftJson.encode(ListSerializer(serializer), get(data).sortedBy { it.id })

    companion object {
        val all: List<RecordList<*>> = listOf(
            RecordList(Jar.serializer(), { it.jars }, { d, l -> d.copy(jars = l) }),
            RecordList(JarEntry.serializer(), { it.entries }, { d, l -> d.copy(entries = l) }),
            RecordList(Expense.serializer(), { it.expenses }, { d, l -> d.copy(expenses = l) }),
            RecordList(Income.serializer(), { it.incomes }, { d, l -> d.copy(incomes = l) }),
            RecordList(Account.serializer(), { it.accounts }, { d, l -> d.copy(accounts = l) }),
            RecordList(NamedItem.serializer(), { it.incomeSources }, { d, l -> d.copy(incomeSources = l) }),
            RecordList(NamedItem.serializer(), { it.categories }, { d, l -> d.copy(categories = l) }),
            RecordList(Loan.serializer(), { it.loans }, { d, l -> d.copy(loans = l) }),
            RecordList(Recurring.serializer(), { it.recurring }, { d, l -> d.copy(recurring = l) }),
            RecordList(Transfer.serializer(), { it.transfers }, { d, l -> d.copy(transfers = l) }),
        )
    }
}
