package moneyjar.phone

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import moneyjar.core.AppData
import moneyjar.core.Money
import moneyjar.core.RecurringDue
import moneyjar.core.emis
import moneyjar.core.paymentReminders
import org.json.JSONArray
import org.json.JSONObject

/**
 * Reminders show even when MoneyJar is closed or locked. So the next ones are kept outside the encrypted file,
 * without the name and amount unless the user turns that on.
 */
class Reminders(private val context: Context) {
    private val saved = context.getSharedPreferences("reminders", Context.MODE_PRIVATE)
    private val notifications = context.getSystemService(NotificationManager::class.java)

    var showsDetails: Boolean
        get() = saved.getBoolean("details", false)
        set(value) = saved.edit().putBoolean("details", value).apply()

    val allowed: Boolean get() = notifications.areNotificationsEnabled()

    fun schedule(data: AppData) {
        // An alarm can be late, and this replaces the list it would read.
        showDue()
        val done = data.loans.flatMap { data.emis(it) }.filter { it.isPaid }.map { it.id } +
            data.expenses.mapNotNull { e -> e.recurring?.let { RecurringDue.id(it.recurringID, it.number) } } +
            data.recurring.flatMap { item -> item.skipped.map { RecurringDue.id(item.id, it) } }
        if (data.loans.isEmpty() && data.recurring.isEmpty()) notifications.cancelAll() else done.toSet().let { paid ->
            notifications.activeNotifications.filter { it.tag in paid }.forEach { notifications.cancel(it.tag, it.id) }
        }
        val list = JSONArray()
        for (r in data.paymentReminders()) {
            val day = r.due.dayAndMonth
            val title = if (showsDetails) "${r.title}${if (r.isEMI) " EMI" else ""} due on $day" else "${if (r.isEMI) "An EMI" else "A payment"} is due on $day"
            val text = if (showsDetails) "${Money.exact(r.amount)}. Open MoneyJar to mark it as paid." else "Open MoneyJar to see it."
            list.put(JSONObject().put("id", r.id).put("at", r.fireAt.epochMillis).put("title", title).put("text", text))
        }
        saved.edit().putString("next", list.toString()).apply()
        setAlarm()
    }

    private fun waiting(): List<JSONObject> = JSONArray(saved.getString("next", "[]")).let { list -> (0 until list.length()).map(list::getJSONObject) }

    /** One alarm, for the soonest. Each time it goes off, the next one is set. */
    private fun setAlarm() {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val wake = PendingIntent.getBroadcast(context, 0, Intent(context, ReminderReceiver::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val next = waiting().minOfOrNull { it.getLong("at") }
        // Can come some minutes late, which needs no extra permission.
        if (next == null) alarms.cancel(wake) else alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, wake)
    }

    /** Also runs after a restart, which clears alarms, so anything missed meanwhile shows then. */
    fun showDue(now: Long = System.currentTimeMillis()) {
        val (due, later) = waiting().partition { it.getLong("at") <= now }
        notifications.createNotificationChannel(NotificationChannel(CHANNEL, "Payment reminders", NotificationManager.IMPORTANCE_DEFAULT))
        val open = PendingIntent.getActivity(context, 1, Intent(context, MainActivity::class.java).setAction(MainActivity.PAYMENTS), PendingIntent.FLAG_IMMUTABLE)
        if (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) for (r in due) {
            notifications.notify(r.getString("id"), 1, Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_jar)
                .setContentTitle(r.getString("title")).setContentText(r.getString("text")).setContentIntent(open).setAutoCancel(true).build())
        }
        saved.edit().putString("next", JSONArray(later).toString()).apply()
        setAlarm()
    }

    private companion object { const val CHANNEL = "payments" }
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Reminders(context).showDue()
}
