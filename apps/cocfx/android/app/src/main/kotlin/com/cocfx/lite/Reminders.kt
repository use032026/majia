package com.cocfx.lite

import android.Manifest
import android.app.Activity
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
import android.os.Handler
import android.os.Looper
import android.util.AtomicFile
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors

private const val REQUEST_NOTIFICATIONS = 0x51B3
private const val CHANNEL = "cocfx.rounds"
private const val FIRE = "com.cocfx.lite.REMINDER"

// Both the receiver and the activity run in the app process. Serialize their
// read/modify/write operations, including resets, away from the platform thread.
private val worker = Executors.newSingleThreadExecutor()
private val main = Handler(Looper.getMainLooper())

private data class Event(val at: Long, val follow: Boolean, val title: String, val body: String)
private data class Schedule(val zh: Boolean, val locked: Boolean, val events: List<Event>)
private data class Request(val schedule: Schedule, val ask: Boolean, val result: MethodChannel.Result)

class Reminders(private val activity: Activity) {
    private val context = activity.applicationContext
    private var pending: Request? = null
    private var locked: Boolean? = null

    fun update(call: MethodCall, result: MethodChannel.Result) {
        if (pending != null) return result.success(false)
        val request = runCatching {
            val args = call.arguments as Map<*, *>
            val zh = (args["language"] as? String ?: Locale.getDefault().language) == "zh"
            val secure = args["locked"] as? Boolean ?: locked ?: true
            val items = args["items"] as List<*>
            require(items.size <= 64)
            val events = items.map {
                val item = it as Map<*, *>
                Event(
                    (item["at"] as Number).toLong(),
                    (item["id"] as String).startsWith("follow:"),
                    (item["title"] as String).take(200),
                    item["body"] as String,
                )
            }.sortedBy { it.at }
            Request(Schedule(zh, secure, events), args["request"] == true, result)
        }.getOrNull() ?: return result.success(false)
        setLocked(request.schedule.locked)
        if (request.ask && Build.VERSION.SDK_INT >= 33 &&
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            pending = request
            try {
                activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
            } catch (_: RuntimeException) {
                pending = null
                submit(request, denied = true)
            }
        } else {
            submit(request)
        }
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQUEST_NOTIFICATIONS) return false
        val request = pending ?: return true
        pending = null
        submit(request, denied = grantResults.firstOrNull() != PackageManager.PERMISSION_GRANTED)
        return true
    }

    private fun submit(request: Request, denied: Boolean = false) {
        val schedule = request.schedule.copy(locked = locked ?: request.schedule.locked)
        worker.execute {
            val ok = runCatching { Queue(context).replace(schedule, request.ask, denied) }.getOrDefault(false)
            main.post { request.result.success(ok) }
        }
    }

    fun setLocked(enabled: Boolean) {
        if (locked == enabled) return
        locked = enabled
        if (enabled) worker.execute { runCatching { Queue(context).hideDetails() } }
    }

    // Flutter calls this at the restore/erase boundary, before sending the new queue.
    fun clearDelivered() {
        worker.execute { runCatching { Queue(context).clear() } }
        dispose()
    }

    fun dispose() {
        val old = pending
        pending = null
        old?.result?.success(false)
    }
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val deliver = when (intent.action) {
            FIRE -> true
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> false
            else -> return
        }
        val app = context.applicationContext
        val result = goAsync()
        worker.execute {
            try {
                runCatching { Queue(app).resume(deliver) }
            } finally {
                result.finish()
            }
        }
    }
}

private class Queue(private val context: Context) {
    private val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    private val notifications = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private val file = AtomicFile(File(context.noBackupFilesDir, "round-reminders.json"))

    // Only one inexact wakeup is needed. Never put checkpoint data in a PendingIntent.
    // A late broadcast always re-reads the latest schedule, even after a cancellation.
    private fun alarm(flags: Int): PendingIntent? = PendingIntent.getBroadcast(
        context, 0, Intent(context, ReminderReceiver::class.java).setAction(FIRE),
        flags or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun cancel() {
        file.delete()
        alarm(PendingIntent.FLAG_NO_CREATE)?.let {
            alarms.cancel(it)
            it.cancel()
        }
    }

    private fun clearNotifications() {
        for (status in notifications.activeNotifications) {
            if (status.notification.channelId == CHANNEL) notifications.cancel(status.tag, status.id)
        }
    }

    fun clear() {
        try {
            cancel()
        } finally {
            clearNotifications()
        }
    }

    fun hideDetails() {
        try {
            val current = read()
            if (current != null && !current.locked) save(current.copy(locked = true))
        } finally {
            clearNotifications()
        }
    }

    private fun allowed(zh: Boolean): Boolean {
        if (!notifications.areNotificationsEnabled()) return false
        val name = if (zh) "巡检与复测提醒" else "Checks and rechecks"
        val channel = notifications.getNotificationChannel(CHANNEL)
        if (channel == null || channel.name.toString() != name) {
            notifications.createNotificationChannel(
                NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
        val configured = notifications.getNotificationChannel(CHANNEL) ?: return false
        return configured.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun replace(schedule: Schedule, ask: Boolean, denied: Boolean): Boolean {
        if (schedule.events.isEmpty() && !ask) {
            cancel()
            return true
        }
        if (denied || !allowed(schedule.zh)) {
            cancel()
            return false
        }
        val now = System.currentTimeMillis()
        save(schedule.copy(events = schedule.events.filter { it.at > now }))
        return true
    }

    private fun read(): Schedule? {
        if (!file.baseFile.exists()) return null
        return try {
            val root = JSONObject(file.readFully().toString(Charsets.UTF_8))
            val rows = root.getJSONArray("events")
            val events = List(rows.length()) { index ->
                val row = rows.getJSONObject(index)
                Event(row.getLong("at"), row.getBoolean("follow"), row.optString("title"), row.optString("body"))
            }
            Schedule(root.getBoolean("zh"), root.getBoolean("locked"), events)
        } catch (_: Exception) {
            cancel()
            null
        }
    }

    private fun save(schedule: Schedule) {
        val next = schedule.events.firstOrNull() ?: return cancel()
        val events = JSONArray()
        for (event in schedule.events) {
            val row = JSONObject().put("at", event.at).put("follow", event.follow)
            if (!schedule.locked) row.put("title", event.title).put("body", event.body)
            events.put(row)
        }
        val bytes = JSONObject().put("zh", schedule.zh).put("locked", schedule.locked)
            .put("events", events).toString().toByteArray()
        try {
            val output = file.startWrite()
            try {
                output.write(bytes)
                file.finishWrite(output)
            } catch (error: Exception) {
                file.failWrite(output)
                throw error
            }
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next.at, checkNotNull(alarm(0)))
        } catch (error: Exception) {
            // A failed replacement must not leave an obsolete schedule active.
            cancel()
            throw error
        }
    }

    fun resume(deliver: Boolean) {
        val schedule = read() ?: return
        if (!allowed(schedule.zh)) return cancel()
        val now = System.currentTimeMillis()
        val (due, future) = schedule.events.partition { it.at <= now }
        save(schedule.copy(events = future))
        // Do not replay old reminders when rebooting or upgrading the app.
        if (deliver && due.isNotEmpty()) notifyDue(schedule, due)
    }

    private fun notifyDue(schedule: Schedule, due: List<Event>) {
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val zh = schedule.zh
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return
        val open = PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_IMMUTABLE)
        val summary = if (zh) "打开 CoCFX 查看巡检提醒" else "Open CoCFX to view your reminders"
        fun builder() = Notification.Builder(context, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setCategory(Notification.CATEGORY_REMINDER)
            .setContentIntent(open)
            .setAutoCancel(true)
            .setContentTitle("CoCFX")
            .setContentText(summary)

        val notice = builder().setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(builder().build())
        if (!schedule.locked) {
            fun label(e: Event): String {
                val action = if (e.follow) {
                    if (zh) "复测" else "Recheck"
                } else {
                    if (zh) "巡检" else "Check"
                }
                return "$action · ${e.body}"
            }
            if (due.size == 1) {
                notice.setContentTitle(due.first().title).setContentText(label(due.first()))
            } else {
                val title = if (zh) "${due.size} 条巡检提醒" else "${due.size} reminders"
                val inbox = Notification.InboxStyle()
                due.take(6).forEach { inbox.addLine("${it.title} · ${label(it)}") }
                notice.setContentTitle(title).setStyle(inbox)
            }
        }
        notifications.notify(CHANNEL, due.first().at.hashCode(), notice.build())
    }
}
