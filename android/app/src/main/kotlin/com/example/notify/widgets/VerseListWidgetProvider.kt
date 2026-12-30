package com.example.notify.widgets

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent

/**
 * The rotating verse widget. Drawing lives in [LockVerses], shared with the
 * notification.
 *
 * Handled in [onReceive] rather than `onUpdate`: Flutter announces new data with
 * this broadcast, and `onUpdate` is skipped when no widget is placed, which is
 * just when the notification is the only thing showing.
 */
class VerseListWidgetProvider : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == AppWidgetManager.ACTION_APPWIDGET_UPDATE ||
            intent.action == AppWidgetManager.ACTION_APPWIDGET_DISABLED ||
            // Resized: how many lines fit has changed.
            intent.action == AppWidgetManager.ACTION_APPWIDGET_OPTIONS_CHANGED
        ) {
            LockVerses.refresh(context)
        }
    }
}
