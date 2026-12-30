package com.example.notify.widgets

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle

/** The verse widget's edit button. Its settings are in the app, so opens them. */
class VerseWidgetEditActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Anything but OK would remove a widget that is being added.
        val id = intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        )
        setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
        LockVerses.refresh(this)
        launchPendingIntent(this, widgetUri("verse-appearance")).send()
        finish()
    }
}
