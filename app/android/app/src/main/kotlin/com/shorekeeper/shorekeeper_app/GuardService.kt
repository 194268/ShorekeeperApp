package com.shorekeeper.shorekeeper_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.nio.charset.StandardCharsets

/**
 * 守听前台服务 —— legacy-android-shell KeepAliveService.java（v0.3.4）的 Kotlin 直迁：
 * SSE 守听 + 回复完成通知 + 断线补课 + 双管道去重 + 跨话题通知 + anti-kill。
 *
 * 与 legacy 的唯一差异：EVENTS_URL 不再硬编码，改由 intent extra「url」下发
 * （Flutter 侧 GuardController 从 DSH 登录 URL 派生，同主机 :7777/api/events，
 *  可在设置页覆盖）。isForeground 抑制标志由 MainActivity 生命周期维护。
 *
 * 事件经 eventSink 回传 Dart（EventChannel shorekeeper/guard/events）：
 *   {"type":"chat-end"|"history"|"topic-activity"|"online"|"offline", ...}
 */
class GuardService : Service() {

    companion object {
        const val STATUS_CHANNEL = "shorekeeper_status"
        const val ALERT_CHANNEL = "shorekeeper_alerts_v2"
        private const val STATUS_NOTIF_ID = 1
        private const val ALERT_NOTIF_ID = 2
        private const val CHAT_END_DEDUPE_MS = 5000L
        private const val ALERT_THROTTLE_MS = 4000L

        /** 前台抑制标志：服务据此决定 chat-end 是否弹通知（legacy 同款） */
        @Volatile var isForeground: Boolean = false

        /** MainActivity 注册的 Dart 回传口（主线程调用） */
        @Volatile var eventSink: ((JSONObject) -> Unit)? = null

        private val mainHandler = Handler(Looper.getMainLooper())

        fun emitToDart(o: JSONObject) {
            val sink = eventSink ?: return
            mainHandler.post { sink(o) }
        }
    }

    private var sseThread: Thread? = null

    @Volatile
    private var running = true
    private var online = false
    private var backoffMs = 3000L

    // 当前话题游标（history 双管道）
    private var lastMsgId: String? = null
    private var firstHistoryAfterReconnect = false
    private var lastChatEndSeenAt = 0L
    private var lastPostAlertAt = 0L
    // 跨话题游标（topic-activity，v0.3.4）
    private var lastActivityId: String? = null

    @Volatile
    private var eventsUrl: String? = null
    private lateinit var nm: NotificationManager

    override fun onCreate() {
        super.onCreate()
        nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val status = NotificationChannel(
            STATUS_CHANNEL, "海岸状态", NotificationManager.IMPORTANCE_LOW)
        val alerts = NotificationChannel(
            ALERT_CHANNEL, "回复提醒", NotificationManager.IMPORTANCE_HIGH)
        alerts.setSound(
            RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build())
        alerts.enableVibration(true)
        alerts.vibrationPattern = longArrayOf(0, 400, 200, 400)
        alerts.lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        nm.createNotificationChannel(status)
        nm.createNotificationChannel(alerts)
        startForeground(STATUS_NOTIF_ID, buildStatusNotif("守望中 — 正在连接海岸…"))
        sseThread = Thread(this::sseLoop, "shorekeeper-sse")
        sseThread?.start()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val url = intent?.getStringExtra("url")
        if (!url.isNullOrEmpty()) {
            val changed = url != eventsUrl
            eventsUrl = url
            if (changed && sseThread?.isAlive != true) {
                sseThread = Thread(this::sseLoop, "shorekeeper-sse")
                sseThread?.start()
            }
        }
        return START_STICKY
    }

    // ---------- SSE 主循环 ----------

    private fun sseLoop() {
        while (running) {
            var conn: HttpURLConnection? = null
            try {
                val url = eventsUrl
                if (url.isNullOrEmpty()) {
                    setOnline(false)
                    sleepBackoff()
                    continue
                }
                conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 8000
                    readTimeout = 60000
                    setRequestProperty("Accept", "text/event-stream")
                }
                if (conn.responseCode != 200) {
                    setOnline(false)
                    sleepBackoff()
                    continue
                }
                setOnline(true)
                backoffMs = 3000
                firstHistoryAfterReconnect = true

                val reader = BufferedReader(
                    InputStreamReader(conn.inputStream, StandardCharsets.UTF_8))
                var event: String? = null
                val data = StringBuilder()
                var line: String?
                while (reader.readLine().also { line = it } != null) {
                    if (line!!.isEmpty()) {
                        if (event != null && data.isNotEmpty()) {
                            handleEvent(event!!, data.toString())
                        }
                        event = null
                        data.setLength(0)
                    } else if (line!!.startsWith("event:")) {
                        event = line!!.substring(6).trim()
                    } else if (line!!.startsWith("data:")) {
                        data.append(line!!.substring(5).trim())
                    }
                }
                setOnline(false)
            } catch (e: Exception) {
                setOnline(false)
            } finally {
                conn?.disconnect()
            }
            if (running) sleepBackoff()
        }
    }

    private fun handleEvent(event: String, data: String) {
        if (event == "chat-end") {
            var reason = ""
            try {
                reason = JSONObject(data).optString("reason", "")
            } catch (ignored: Exception) {}
            val cancelled = reason == "cancelled_by_user"
            lastChatEndSeenAt = System.currentTimeMillis()
            emitToDart(JSONObject().put("type", "chat-end").put("cancelled", cancelled))
            if (!isForeground) {
                postAlert(if (cancelled) "生成已中止" else "回复已完成，点击回到海岸")
            }
        } else if (event == "history") {
            handleHistory(data)
        } else if (event == "topic-activity") {
            handleTopicActivity(data)
        }
    }

    /**
     * 双管道通知（当前话题）：①重连补课 ②在线管道（PC 写当前话题，无 chat-end）。
     * 去重：chat-end 后 5 秒内的 history 视为同一条。
     */
    private fun handleHistory(data: String) {
        try {
            val msgs = JSONObject(data).optJSONArray("messages") ?: return
            if (msgs.length() == 0) return
            val last = msgs.getJSONObject(msgs.length() - 1)
            val id = last.optString("id", "")
            if (id.isEmpty()) return

            val isNew = lastMsgId != null && id != lastMsgId
            val isCatchUp = firstHistoryAfterReconnect
            firstHistoryAfterReconnect = false

            if (isNew && last.optString("role", "") == "assistant" && !isForeground) {
                val justHadChatEnd =
                    System.currentTimeMillis() - lastChatEndSeenAt < CHAT_END_DEDUPE_MS
                if (isCatchUp || !justHadChatEnd) {
                    postAlert("回复已完成，点击回到海岸")
                }
            }
            lastMsgId = id
        } catch (ignored: Exception) {
        }
    }

    /** 跨话题管道（v0.3.4）：非当前话题文件变化 → 通知（带话题名）。 */
    private fun handleTopicActivity(data: String) {
        try {
            val j = JSONObject(data)
            val lastId = j.optString("lastId", "")
            if (lastId.isEmpty()) return
            val lastRole = j.optString("lastRole", "")
            val isNew = lastActivityId == null || lastId != lastActivityId
            if (isNew && lastRole == "assistant" && !isForeground) {
                val justHadChatEnd =
                    System.currentTimeMillis() - lastChatEndSeenAt < CHAT_END_DEDUPE_MS
                if (!justHadChatEnd) {
                    val tn = j.optJSONObject("topic")?.optString("name", "") ?: ""
                    val text = if (tn.isEmpty()) "回复已完成，点击回到海岸"
                        else "「${tn.take(10)}」回复已完成，点击回到海岸"
                    postAlert(text)
                }
            }
            lastActivityId = lastId
        } catch (ignored: Exception) {
        }
    }

    // ---------- 通知 ----------

    private fun postAlert(text: String) {
        val now = System.currentTimeMillis()
        if (now - lastPostAlertAt < ALERT_THROTTLE_MS) return
        lastPostAlertAt = now

        val open = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pi = PendingIntent.getActivity(this, 0, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val b = Notification.Builder(this, ALERT_CHANNEL)
            .setContentTitle("守岸人")
            .setContentText(text)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(pi)
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setPriority(Notification.PRIORITY_HIGH)
        nm.notify(ALERT_NOTIF_ID, b.build())
    }

    private fun buildStatusNotif(text: String): Notification =
        Notification.Builder(this, STATUS_CHANNEL)
            .setContentTitle("守岸人")
            .setContentText(text)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .build()

    private fun setOnline(ok: Boolean) {
        if (online != ok) {
            online = ok
            nm.notify(STATUS_NOTIF_ID, buildStatusNotif(
                if (ok) "海岸在线 — 桥连接正常" else "海岸沉默 — 等待 Tailscale"))
            emitToDart(JSONObject().put("type", if (ok) "online" else "offline"))
        }
    }

    private fun sleepBackoff() {
        try {
            Thread.sleep(backoffMs)
            backoffMs = (backoffMs * 2).coerceAtMost(30000)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // anti-kill：用户滑掉任务卡时服务自重启（legacy 同款）
        val restart = Intent(this, GuardService::class.java)
        startForegroundService(restart)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        running = false
        sseThread?.interrupt()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
