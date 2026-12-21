package com.yeqiu.mjolnir

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Receives the desktop token only from the permission-checked ADB shell. */
class DesktopLinkReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != "com.yeqiu.mjolnir.DESKTOP_LINK") return
        val token = intent.getStringExtra("token") ?: return
        if (!Regex("^[A-Za-z0-9_-]{43}$").matches(token)) return
        context.getSharedPreferences("desktop_link", Context.MODE_PRIVATE)
            .edit().putString("token", token).apply()
    }
}
