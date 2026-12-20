package com.shorekeeper.shorekeeper_app

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.plugin.common.MethodChannel

/**
 * 审批通知栏快捷操作 —— 通知上直接「允许 / 拒绝」。
 *
 * Dart 侧 ApprovalNotify（app/lib/guard/approval_notify.dart）经
 * MethodChannel `shorekeeper/approvals` 下发 show/cancel；点按动作走
 * [ApprovalReplyReceiver] 广播回投 `respond`（requestId + optionId）。
 * 通知 id 由 requestId 哈希稳定生成，cancel 精确撤下。
 */
object ApprovalNotify {

    const val CHANNEL_ID = "shorekeeper_approvals"
    const val METHOD_CHANNEL = "shorekeeper/approvals"

    /** Dart 回调通道（configureFlutterEngine 时注入；引擎销毁时置空）。 */
    @Volatile
    var dartChannel: MethodChannel? = null

    private const val ACTION_RESPOND = "com.shorekeeper.shorekeeper_app.APPROVAL_RESPOND"
    private const val EXTRA_REQUEST = "requestId"
    private const val EXTRA_OPTION = "optionId"

    fun show(context: Context, args: Map<*, *>) {
        val requestId = args["requestId"]?.toString() ?: return
        val title = args["title"]?.toString() ?: "审批请求"
        val body = args["body"]?.toString() ?: ""
        val options = (args["options"] as? List<*>)?.filterIsInstance<Map<*, *>>() ?: emptyList()
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            val ch = android.app.NotificationChannel(
                CHANNEL_ID, "审批请求", NotificationManager.IMPORTANCE_HIGH)
            ch.description = "Agent 请求执行操作，可在此直接允许或拒绝"
            nm.createNotificationChannel(ch)
        }
        val contentPi = PendingIntent.getActivity(
            context, requestId.hashCode(),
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
            .setContentTitle(title)
            .setContentText(body.ifEmpty { "请选择允许或拒绝" })
            .setStyle(Notification.BigTextStyle().bigText(body.ifEmpty { title }))
            .setContentIntent(contentPi)
            .setAutoCancel(true)
        for (o in options.take(2)) {
            val optionId = o["optionId"]?.toString() ?: continue
            val label = o["label"]?.toString() ?: optionId
            val pi = PendingIntent.getBroadcast(
                context, (requestId + optionId).hashCode(),
                Intent(ACTION_RESPOND)
                    .setPackage(context.packageName)
                    .putExtra(EXTRA_REQUEST, requestId)
                    .putExtra(EXTRA_OPTION, optionId),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            // int 图标构造在 API 26+ 标记 deprecated 但全版本可编译；null 图标会撞
            // androidx IconCompat 非空重载，故不用 Builder(null, …)
            @Suppress("DEPRECATION")
            b.addAction(Notification.Action.Builder(context.applicationInfo.icon, label, pi).build())
        }
        nm.notify(notifId(requestId), b.build())
    }

    fun cancel(context: Context, requestId: String) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(notifId(requestId))
    }

    private fun notifId(requestId: String) = requestId.hashCode()

    /** 通知动作点按 → 回投 Dart。 */
    class ApprovalReplyReceiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val requestId = intent.getStringExtra(EXTRA_REQUEST) ?: return
            val optionId = intent.getStringExtra(EXTRA_OPTION) ?: return
            cancel(context, requestId)
            val ch = dartChannel
            if (ch != null) {
                ch.invokeMethod("respond", mapOf("requestId" to requestId, "optionId" to optionId))
            }
        }
    }
}
