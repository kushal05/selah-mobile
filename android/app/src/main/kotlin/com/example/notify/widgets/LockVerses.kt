package com.example.notify.widgets

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import androidx.core.app.NotificationCompat
import com.example.notify.R
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONObject
import java.util.TimeZone

/** One verse, and where tapping it goes (null when it has no location). */
class LockVerse(val key: String, val text: String, val reference: String, val uri: Uri)

/**
 * The rotating verse list: the widget and the optional notification.
 *
 * Which verse shows is worked out from the clock plus how often the user has
 * pressed next or previous, so the two always agree and a missed
 * alarm (phone off, battery saver) cannot leave them behind. Flutter publishes
 * the list as `lock_verses` (LockVerses.encode in widget_data_publisher.dart).
 */
object LockVerses {
    const val ACTION_NEXT = "com.example.notify.LOCK_VERSE_NEXT"
    const val ACTION_PREVIOUS = "com.example.notify.LOCK_VERSE_PREVIOUS"
    private const val ACTION_TICK = "com.example.notify.LOCK_VERSE_TICK"

    private const val KEY_DATA = "lock_verses"
    private const val PREFS = "lock_verses_state"
    private const val KEY_STEP = "step"
    private const val KEY_SLOT = "slot"
    private const val KEY_SHOWN = "shown"
    private const val KEY_LIST = "list"
    private const val CHANNEL = "selah_lock_verses"
    private const val NOTIFICATION_ID = 730_001

    private class Config(
        val listName: String,
        val intervalMs: Long,
        val notification: Boolean,
        val verses: List<LockVerse>,
    ) {
        /** Changes when the verses, their order or the interval do. */
        val order = "$intervalMs|" + verses.joinToString("|") { it.key }.hashCode()
    }

    /** Redraws the widgets and notification, and sets the next change. */
    fun refresh(context: Context) {
        val config = read(context)
        keepShownVerse(context, config)
        val verse = config.verses.getOrNull(currentIndex(context, config))
        drawWidgets(context, verse, config.verses.size > 1)
        drawNotification(context, config, verse)
        scheduleNext(context, config)
        prefs(context).edit()
            .putLong(KEY_SLOT, slot(config))
            .putString(KEY_SHOWN, verse?.key)
            .putString(KEY_LIST, config.order)
            .apply()
    }

    /**
     * When the list or how often it changes was edited, the clock alone would
     * land on some other verse. Steps so that the one on screen stays until it
     * is next due to change, if it is still in the list.
     */
    private fun keepShownVerse(context: Context, config: Config) {
        val prefs = prefs(context)
        if (prefs.getString(KEY_LIST, null) == config.order) return
        val shown = prefs.getString(KEY_SHOWN, null) ?: return
        val index = config.verses.indexOfFirst { it.key == shown }
        if (index < 0) return
        val now = slot(config)
        prefs.edit()
            .putInt(KEY_STEP, (index - Math.floorMod(now, config.verses.size.toLong())).toInt())
            .putLong(KEY_SLOT, now)
            .putString(KEY_LIST, config.order)
            .apply()
    }

    /**
     * Steps from the verse on screen. The clock may have moved on since it was
     * drawn, as the alarm can be late; adding to the clock's own verse would
     * then skip one, or draw the same one again.
     */
    fun step(context: Context, by: Int) {
        val prefs = prefs(context)
        val config = read(context)
        keepShownVerse(context, config)
        val now = slot(config)
        val late = now - prefs.getLong(KEY_SLOT, now)
        prefs.edit().putInt(KEY_STEP, (prefs.getInt(KEY_STEP, 0) + by - late).toInt()).apply()
        refresh(context)
    }

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** How many changes the clock has been through. */
    private fun slot(config: Config): Long = Math.floorDiv(localNow(), config.intervalMs)

    private fun read(context: Context): Config = try {
        val json = JSONObject(HomeWidgetPlugin.getData(context).getString(KEY_DATA, null) ?: "{}")
        val version = json.optString("version")
        val list = json.optJSONArray("verses")
        Config(
            listName = json.optString("list"),
            intervalMs = json.optLong("intervalHours", 24).coerceIn(1, 24) * 3_600_000L,
            notification = json.optBoolean("notification"),
            verses = (0 until (list?.length() ?: 0)).mapNotNull { i ->
                val o = list!!.optJSONObject(i) ?: return@mapNotNull null
                LockVerse(o.optString("id"), o.optString("text"), o.optString("reference"), openUri(o, version))
            },
        )
    } catch (_: Exception) {
        Config("", 86_400_000L, false, emptyList())
    }

    private fun openUri(o: JSONObject, version: String): Uri {
        if (o.isNull("book") || o.isNull("chapter")) return widgetUri("verse-lists")
        return widgetUri("verse").buildUpon().apply {
            appendQueryParameter("book", o.optInt("book").toString())
            appendQueryParameter("chapter", o.optInt("chapter").toString())
            if (!o.isNull("verse")) appendQueryParameter("verse", o.optInt("verse").toString())
            if (version.isNotEmpty()) appendQueryParameter("version", version)
        }.build()
    }

    /** Local time, so a daily verse changes at the user's midnight. */
    private fun localNow(): Long {
        val now = System.currentTimeMillis()
        return now + TimeZone.getDefault().getOffset(now)
    }

    private fun currentIndex(context: Context, config: Config): Int {
        if (config.verses.isEmpty()) return -1
        return Math.floorMod(
            slot(config) + prefs(context).getInt(KEY_STEP, 0),
            config.verses.size.toLong(),
        ).toInt()
    }

    private fun drawWidgets(context: Context, verse: LockVerse?, canStep: Boolean) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        val ids = manager.getAppWidgetIds(ComponentName(context, VerseListWidgetProvider::class.java))
        if (ids.isEmpty()) return
        val views = RemoteViews(context.packageName, R.layout.widget_verse_list)
        views.setTextViewText(
            R.id.verse_text,
            verse?.text ?: context.getString(R.string.widget_verse_list_empty),
        )
        views.setTextViewText(R.id.verse_reference, verse?.reference ?: "")
        views.setViewVisibility(R.id.verse_bar, if (verse == null) View.GONE else View.VISIBLE)
        val steppers = if (canStep) View.VISIBLE else View.GONE
        views.setViewVisibility(R.id.verse_previous, steppers)
        views.setViewVisibility(R.id.verse_next, steppers)
        views.setOnClickPendingIntent(R.id.verse_previous, broadcast(context, ACTION_PREVIOUS))
        views.setOnClickPendingIntent(R.id.verse_next, broadcast(context, ACTION_NEXT))
        views.setOnClickPendingIntent(
            android.R.id.background,
            launchPendingIntent(context, verse?.uri ?: widgetUri("verse-lists")),
        )
        manager.updateAppWidget(ids, views)
    }

    private fun drawNotification(context: Context, config: Config, verse: LockVerse?) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (!config.notification || verse == null) {
            manager.cancel(NOTIFICATION_ID)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // Default importance with no sound, rather than low: phones can be
            // set to leave low ("silent") notifications off the lock screen.
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL,
                    context.getString(R.string.lock_verses_channel),
                    NotificationManager.IMPORTANCE_DEFAULT,
                ).apply {
                    description = context.getString(R.string.lock_verses_channel_desc)
                    setSound(null, null)
                    enableVibration(false)
                    setShowBadge(false)
                },
            )
        }
        val builder = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_selah)
            .setColor(context.getColor(R.color.notification_accent))
            .setContentTitle(verse.reference)
            .setContentText(verse.text)
            .setSubText(config.listName)
            .setStyle(NotificationCompat.BigTextStyle().bigText(verse.text))
            .setContentIntent(launchPendingIntent(context, verse.uri))
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setShowWhen(false)
        if (config.verses.size > 1) {
            builder.addAction(
                R.drawable.ic_widget_previous,
                context.getString(R.string.widget_verse_previous),
                broadcast(context, ACTION_PREVIOUS),
            )
            builder.addAction(
                R.drawable.ic_widget_chevron,
                context.getString(R.string.widget_verse_next),
                broadcast(context, ACTION_NEXT),
            )
        }
        manager.notify(NOTIFICATION_ID, builder.build())
    }

    private fun scheduleNext(context: Context, config: Config) {
        val alarms = context.getSystemService(AlarmManager::class.java) ?: return
        val tick = broadcast(context, ACTION_TICK)
        val widgets = AppWidgetManager.getInstance(context)
            ?.getAppWidgetIds(ComponentName(context, VerseListWidgetProvider::class.java))
        if (config.verses.size < 2 || (!config.notification && (widgets == null || widgets.isEmpty()))) {
            alarms.cancel(tick)
            return
        }
        val local = localNow()
        val wait = config.intervalMs - Math.floorMod(local, config.intervalMs)
        // Not a wake-up: nobody sees the verse until the phone wakes anyway. A
        // window, as a plain alarm set a day ahead may come hours late.
        alarms.setWindow(AlarmManager.RTC, System.currentTimeMillis() + wait, 600_000L, tick)
    }

    private fun broadcast(context: Context, action: String): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, LockVersesReceiver::class.java).setAction(action),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
}

class LockVersesReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            LockVerses.ACTION_NEXT -> LockVerses.step(context, 1)
            LockVerses.ACTION_PREVIOUS -> LockVerses.step(context, -1)
            else -> LockVerses.refresh(context)
        }
    }
}
