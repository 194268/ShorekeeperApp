package com.shorekeeper.shorekeeper_app

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * 回复完成系统通知（复测 #12 新功能）。
 *
 * Dart 侧 CompletionNotify 在应用**后台**收到 DSH/ZCode 的回复完成事件时，
 * 经 MethodChannel `shorekeeper/reply_notify` 下发 show；前台走应用内横幅，
 * 不经过这里。VCP 的后台通知由 GuardService 的「回复提醒」通道负责（
 * isForeground 抑制），与本通道互不重复。
 * 通知 id 由 platform+title 稳定哈希 —— 同一会话的后续完成覆盖前一条。
 */
object ReplyNotify {

    const val CHANNEL_ID = "shorekeeper_replies"
    const val METHOD_CHANNEL = "shorekeeper/reply_notify"

    fun show(context: Context, args: Map<*, *>) {
        val platform = args["platform"]?.toString() ?: "Agent"
        val title = args["title"]?.toString() ?: "会话"
        val body = args["body"]?.toString() ?: ""
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            val ch = android.app.NotificationChannel(
                CHANNEL_ID, "Agent 回复完成", NotificationManager.IMPORTANCE_DEFAULT)
            ch.description = "DSH / ZCode 会话生成完成时提醒"
            nm.createNotificationChannel(ch)
        }
        val contentPi = PendingIntent.getActivity(
            context, ("reply:$platform:$title").hashCode(),
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

        val b = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
            .setSmallIcon(context.applicationInfo.icon)
            .setContentTitle("$platform · $title")
            .setContentText(body.ifEmpty { "回复已完成" })
            .setStyle(Notification.BigTextStyle().bigText(body.ifEmpty { "$platform $title 回复已完成" }))
            .setContentIntent(contentPi)
            .setAutoCancel(true)
        nm.notify(("reply:$platform:$title").hashCode(), b.build())
    }
}
