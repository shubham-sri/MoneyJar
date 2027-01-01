package moneyjar.core

import kotlinx.serialization.Serializable
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import kotlin.math.floor

/** A moment as Swift stores it: seconds since 1 January 2001, UTC. Kept exactly as received, so both devices get the same digest. */
@Serializable
@JvmInline
value class Moment(val seconds: Double) : Comparable<Moment> {
    override fun compareTo(other: Moment) = seconds.compareTo(other.seconds)
    val epochMillis: Long get() = floor((seconds + OFFSET) * 1000).toLong()
    fun day(zone: ZoneId = ZoneId.systemDefault()): LocalDate = Instant.ofEpochSecond(floor(seconds + OFFSET).toLong()).atZone(zone).toLocalDate()

    companion object {
        private const val OFFSET = 978_307_200.0
        fun ofMillis(millis: Long) = Moment(millis / 1000.0 - OFFSET)
        fun now() = ofMillis(System.currentTimeMillis())
        fun startOf(day: LocalDate, zone: ZoneId = ZoneId.systemDefault()) = ofMillis(day.atStartOfDay(zone).toInstant().toEpochMilli())

        /** A day picked in a form. Today keeps the time, so the newest is listed first; a day that wasn't changed keeps its own. */
        fun picked(day: LocalDate, original: Moment? = null): Moment = when {
            original != null && original.day() == day -> original
            day == LocalDate.now() -> now()
            else -> ofMillis(day.atTime(12, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli())
        }
    }
}

val LocalDate.yearMonth: YearMonth get() = YearMonth.from(this)
