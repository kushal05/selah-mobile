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
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.Layout
import android.text.SpannableString
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.text.style.AlignmentSpan
import android.text.style.TypefaceSpan
import android.util.TypedValue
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
        val style: Style,
    ) {
        /** Changes when the verses, their order or the interval do, not the look. */
        val order = "$intervalMs|" + verses.joinToString("|") { it.key }.hashCode()
    }

    private class Colors(val surface: Int, val text: Int, val reference: Int)

    /**
     * How the widget looks: VerseWidgetStyle in verse_widget_style.dart, whose
     * preview has the same colours.
     */
    private class Style(json: JSONObject) {
        /** 0 is solid, 100 leaves only the text. */
        val transparency = json.optInt("transparency").coerceIn(0, 100)
        /** Null follows the phone's light or dark theme. */
        val colors = when (json.optString("colors")) {
            "light" -> Colors(0xFFFFFFFF.toInt(), 0xFF14121F.toInt(), 0xFF2D6CDF.toInt())
            "dark" -> Colors(0xFF1B1A24.toInt(), 0xFFFFFFFF.toInt(), 0xFF9DBDFF.toInt())
            else -> null
        }
        /** In sp; 0 fits the verse to the widget. */
        val verseSize = json.optInt("verseSize").toFloat()
        val verseFont: String = json.optString("verseFont")
        val referenceSize = json.optInt("referenceSize", 13).toFloat()
        val referenceFont: String = json.optString("referenceFont")
        val centered = json.optBoolean("centered")
        val buttons = json.optBoolean("buttons", true)
    }

    /** Redraws the widgets and notification, and sets the next change. */
    fun refresh(context: Context) {
        val config = read(context)
        keepShownVerse(context, config)
        val verse = config.verses.getOrNull(currentIndex(context, config))
        drawWidgets(context, config, verse)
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
            style = Style(json.optJSONObject("style") ?: JSONObject()),
        )
    } catch (_: Exception) {
        Config("", 86_400_000L, false, emptyList(), Style(JSONObject()))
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

    private fun drawWidgets(context: Context, config: Config, verse: LockVerse?) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        val ids = manager.getAppWidgetIds(ComponentName(context, VerseListWidgetProvider::class.java))
        if (ids.isEmpty()) return
        for (id in ids) {
            manager.updateAppWidget(id, widget(context, config, verse, manager.getAppWidgetOptions(id)))
        }
    }

    private fun widget(context: Context, config: Config, verse: LockVerse?, options: Bundle): RemoteViews {
        val style = config.style
        val colors = style.colors
        val views = RemoteViews(
            context.packageName,
            if (colors == null) R.layout.widget_verse_list else R.layout.widget_verse_list_colored,
        )
        fun show(id: Int, visible: Boolean) =
            views.setViewVisibility(id, if (visible) View.VISIBLE else View.GONE)

        views.setInt(android.R.id.background, "setImageAlpha", 255 * (100 - style.transparency) / 100)
        if (colors != null) {
            views.setInt(android.R.id.background, "setColorFilter", colors.surface)
            views.setTextColor(R.id.verse_text, colors.text)
            views.setTextColor(R.id.verse_text_sized, colors.text)
            views.setInt(R.id.verse_image, "setColorFilter", colors.text)
            views.setTextColor(R.id.verse_reference, colors.reference)
            views.setInt(R.id.verse_reference_image, "setColorFilter", colors.reference)
            for (button in listOf(R.id.verse_previous_start, R.id.verse_previous, R.id.verse_next)) {
                views.setInt(button, "setColorFilter", colors.text)
            }
        }

        val steppers = style.buttons && config.verses.size > 1
        val metrics = context.resources.displayMetrics
        val text = verse?.text ?: context.getString(R.string.widget_verse_list_empty)
        val reference = verse?.reference ?: ""
        // Upright, a widget is as wide as its least and as tall as its most.
        val width = (options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH).takeIf { it > 0 } ?: 250) - 32
        val room = verseRoom(context, options, style, verse != null)

        val verseFont = bundledFont(context, style.verseFont)
        val sized = style.verseSize > 0
        show(R.id.verse_image, verseFont != null)
        show(R.id.verse_text, verseFont == null && !sized)
        show(R.id.verse_text_sized, verseFont == null && sized)
        if (verseFont != null) {
            views.setImageViewBitmap(
                R.id.verse_image,
                picture(context, text, verseFont, style, style.verseSize, width, room ?: (100 * metrics.density)),
            )
            views.setContentDescription(R.id.verse_image, text)
        } else {
            val view = if (sized) R.id.verse_text_sized else R.id.verse_text
            if (sized) {
                views.setTextViewTextSize(view, TypedValue.COMPLEX_UNIT_SP, style.verseSize)
                views.setInt(
                    view,
                    "setMaxLines",
                    room?.let { (it / lineHeight(context, style.verseFont, style.verseSize)).toInt().coerceAtLeast(1) }
                        ?: Int.MAX_VALUE,
                )
            }
            views.setTextViewText(view, styled(text, style.verseFont, style))
        }

        val referenceFont = if (verse == null) null else bundledFont(context, style.referenceFont)
        show(R.id.verse_reference_image, referenceFont != null)
        show(R.id.verse_reference, referenceFont == null)
        if (referenceFont != null) {
            views.setImageViewBitmap(
                R.id.verse_reference_image,
                picture(
                    context, reference, referenceFont, style, style.referenceSize,
                    if (steppers) width - 88 else width, null,
                ),
            )
            views.setContentDescription(R.id.verse_reference_image, reference)
        } else {
            views.setTextViewTextSize(R.id.verse_reference, TypedValue.COMPLEX_UNIT_SP, style.referenceSize)
            views.setTextViewText(R.id.verse_reference, styled(reference, style.referenceFont, style))
        }

        show(R.id.verse_bar, verse != null)
        show(R.id.verse_previous_start, steppers && style.centered)
        show(R.id.verse_previous, steppers && !style.centered)
        show(R.id.verse_next, steppers)
        val previous = broadcast(context, ACTION_PREVIOUS)
        views.setOnClickPendingIntent(R.id.verse_previous_start, previous)
        views.setOnClickPendingIntent(R.id.verse_previous, previous)
        views.setOnClickPendingIntent(R.id.verse_next, broadcast(context, ACTION_NEXT))
        views.setOnClickPendingIntent(
            R.id.verse_root,
            launchPendingIntent(context, verse?.uri ?: widgetUri("verse-lists")),
        )
        return views
    }

    private val fonts = mutableMapOf<String, Typeface?>()

    /** A font that comes with the app, or null for the phone's own. */
    private fun bundledFont(context: Context, font: String): Typeface? {
        if (font.firstOrNull()?.isUpperCase() != true) return null
        return fonts.getOrPut(font) {
            try {
                Typeface.createFromAsset(context.assets, "flutter_assets/assets/fonts/$font.ttf")
            } catch (_: Exception) {
                null
            }
        }
    }

    /**
     * [text] as a white picture, for the layout to colour. [width] is in dp.
     * With a [height], in pixels, as much of the text as fits, in the middle of
     * it; at size 0, as large as fits. Without, one bold line.
     */
    private fun picture(
        context: Context, text: String, font: Typeface, style: Style, sp: Float, width: Int, height: Float?,
    ): Bitmap {
        val metrics = context.resources.displayMetrics
        val pixels = (width * metrics.density).toInt().coerceAtLeast(1)
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = font
            color = Color.WHITE
            isFakeBoldText = height == null
        }
        fun layout(size: Float, lines: Int): StaticLayout {
            paint.textSize = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, size, metrics)
            return StaticLayout.Builder.obtain(text, 0, text.length, paint, pixels)
                .setAlignment(if (style.centered) Layout.Alignment.ALIGN_CENTER else Layout.Alignment.ALIGN_NORMAL)
                .setMaxLines(lines)
                .setEllipsize(TextUtils.TruncateAt.END)
                .build()
        }
        var size = if (sp > 0) sp else 20f
        var drawn = layout(size, if (height == null) 1 else Int.MAX_VALUE)
        if (height != null) {
            while (sp <= 0 && size > 12 && drawn.height > height) drawn = layout(--size, Int.MAX_VALUE)
            if (drawn.height > height) {
                val fit = (0 until drawn.lineCount).count { drawn.getLineBottom(it) <= height }
                drawn = layout(size, fit.coerceAtLeast(1))
            }
        }
        val tall = maxOf(height?.toInt() ?: 0, drawn.height, 1)
        return Bitmap.createBitmap(metrics, pixels, tall, Bitmap.Config.ARGB_8888).also {
            val canvas = Canvas(it)
            canvas.translate(0f, (tall - drawn.height) / 2f)
            drawn.draw(canvas)
        }
    }

    /** Spans, as a widget's font and alignment cannot be set any other way. */
    private fun styled(text: String, font: String, style: Style): CharSequence =
        SpannableString(text).apply {
            if (font.isNotEmpty()) setSpan(TypefaceSpan(font), 0, length, 0)
            if (style.centered) {
                setSpan(AlignmentSpan.Standard(Layout.Alignment.ALIGN_CENTER), 0, length, 0)
            }
        }

    private fun lineHeight(context: Context, font: String, sp: Float) = Paint().apply {
        typeface = bundledFont(context, font)
            ?: Typeface.create(font.ifEmpty { "sans-serif" }, Typeface.NORMAL)
        textSize = TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_SP, sp, context.resources.displayMetrics,
        )
    }.fontSpacing

    /**
     * How tall the verse can be, in pixels; null if the phone does not say. Text
     * only ends in "…" at a set number of lines; otherwise its last one is cut
     * through.
     */
    private fun verseRoom(context: Context, options: Bundle, style: Style, bar: Boolean): Float? {
        val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
        if (height <= 0) return null
        val density = context.resources.displayMetrics.density
        val barHeight =
            if (bar) maxOf(40 * density, lineHeight(context, style.referenceFont, style.referenceSize)) else 0f
        // 16dp: the padding above and below. 4dp: the room text keeps around itself.
        return ((height - 16 - 4) * density - barHeight).coerceAtLeast(1f)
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
