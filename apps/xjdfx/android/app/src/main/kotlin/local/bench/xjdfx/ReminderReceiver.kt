package local.bench.xjdfx

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.sqlite.SQLiteDatabase
import android.os.Build
import androidx.core.app.NotificationCompat
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

private const val CHANNEL = "repair_reminders"
private const val CHECK_DUE = "local.bench.xjdfx.CHECK_DUE"
private const val FLAGS = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
private val worker = Executors.newSingleThreadExecutor()

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            CHECK_DUE, Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED -> {
                val pending = goAsync()
                val app = context.applicationContext
                worker.execute {
                    try {
                        ReminderQueue(app).deliverDue()
                    } catch (_: RuntimeException) {
                        // The database stays available for a retry at next start.
                    } finally {
                        pending.finish()
                    }
                }
            }
        }
    }
}

/**
 * Schedule only the next wakeup, even for a large repair log. All mutations
 * and broadcasts run on the same serial worker. Only the opaque reminder key,
 * timestamp and language are retained, outside the system backup directory.
 */
internal class ReminderQueue(private val context: Context) {
    private val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    private val wakeup by lazy {
        val intent = Intent(context, ReminderReceiver::class.java).setAction(CHECK_DUE)
        PendingIntent.getBroadcast(context, 0, intent, FLAGS)
    }

    private val db: SQLiteDatabase
        get() = database ?: SQLiteDatabase.openOrCreateDatabase(
            File(context.noBackupFilesDir, "reminders.sqlite"), null
        ).also {
            it.rawQuery("PRAGMA secure_delete=ON", null).use { query -> query.moveToFirst() }
            it.execSQL("CREATE TABLE IF NOT EXISTS reminders (id TEXT PRIMARY KEY, at_ms INTEGER NOT NULL, zh INTEGER NOT NULL)")
            it.execSQL("CREATE INDEX IF NOT EXISTS by_time ON reminders(at_ms)")
            database = it
        }

    private companion object {
        // Accessed exclusively from worker. No Activity is retained.
        var database: SQLiteDatabase? = null
    }

    fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val chinese = context.resources.configuration.locales[0].language == "zh"
            manager.createNotificationChannel(NotificationChannel(
                CHANNEL, if (chinese) "维修提醒" else "Repair reminders",
                NotificationManager.IMPORTANCE_DEFAULT
            ))
        }
    }

    fun allowed(): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        if (!manager.areNotificationsEnabled()) return false
        return Build.VERSION.SDK_INT < 26 ||
            manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun submit(result: MethodChannel.Result? = null, action: ReminderQueue.() -> Boolean) {
        worker.execute {
            val ok = try { action() } catch (_: RuntimeException) { false }
            result?.success(ok)
        }
    }

    fun clear(): Boolean {
        db.delete("reminders", null, null)
        alarms.cancel(wakeup)
        manager.cancelAll()
        return true
    }

    fun update(id: String, at: Long, body: String): Boolean {
        val future = at > System.currentTimeMillis()
        if (future) {
            createChannel()
            if (!allowed()) return false
            // Never put customer or ticket text in the notification.
            val zh = if (body.any { it in '\u4e00'..'\u9fff' }) 1 else 0
            db.execSQL(
                "INSERT OR REPLACE INTO reminders(id,at_ms,zh) VALUES(?,?,?)",
                arrayOf(id, at, zh)
            )
        } else {
            db.delete("reminders", "id=?", arrayOf(id))
        }
        manager.cancel(id, 1)
        scheduleNext()
        return true
    }

    private fun scheduleNext() {
        val next = db.rawQuery("SELECT at_ms FROM reminders ORDER BY at_ms LIMIT 1", null).use {
            if (it.moveToFirst()) it.getLong(0) else null
        }
        if (next == null) {
            alarms.cancel(wakeup)
        } else {
            // Inexact local reminders avoid requesting exact-alarm privileges.
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, wakeup)
        }
    }

    @SuppressLint("MissingPermission") // allowed() checks POST_NOTIFICATIONS immediately before delivery.
    fun deliverDue(): Boolean {
        val now = System.currentTimeMillis().toString()
        val due = db.rawQuery("SELECT id,zh FROM reminders WHERE at_ms<=?", arrayOf(now))
        due.use {
            if (it.moveToFirst()) {
                createChannel()
                if (allowed()) {
                    val intent = Intent(context, MainActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    val open = PendingIntent.getActivity(context, 1, intent, FLAGS)
                    do {
                        val body = if (it.getInt(1) == 1) {
                            "有一张维修工单需要跟进。"
                        } else {
                            "A repair ticket is due for follow-up."
                        }
                        val notification = NotificationCompat.Builder(context, CHANNEL)
                            .setSmallIcon(R.drawable.ic_stat_repair)
                            .setContentTitle("XJDFX")
                            .setContentText(body)
                            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                            .setCategory(NotificationCompat.CATEGORY_REMINDER)
                            .setAutoCancel(true)
                            .setContentIntent(open)
                            .build()
                        manager.notify(it.getString(0), 1, notification)
                    } while (it.moveToNext())
                }
                db.delete("reminders", "at_ms<=?", arrayOf(now))
            }
        }
        scheduleNext()
        return true
    }
}
