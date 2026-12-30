package com.shorekeeper.shorekeeper_app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.URL

/**
 * Flutter 壳 —— legacy MainActivity 的职责直迁：
 * - isForeground 前台抑制标志（onResume/onPause 维护，GuardService 据此抑制通知）
 * - POST_NOTIFICATIONS 请求（Android 13+）
 * - Tailscale 双发行版探测与拉起（官方/Play 与 F-Droid）
 * - 桥探针（HEAD，3s 超时，任何 HTTP 响应 = 隧道已通）
 * - GuardService 启停 + SSE 事件回传 Dart（EventChannel）
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL_GUARD = "shorekeeper/guard"
        private const val CHANNEL_EVENTS = "shorekeeper/guard/events"
        private const val PROBE_TIMEOUT_MS = 3000

        // 双发行版防御：官方/Play = com.tailscale.ipn，F-Droid = io.tailscale.ipn
        private val TS_PACKAGES = arrayOf("com.tailscale.ipn", "io.tailscale.ipn")

    }

    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onResume() {
        super.onResume()
        GuardService.isForeground = true
    }

    override fun onPause() {
        super.onPause()
        GuardService.isForeground = false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        requestNotifPermission()

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, events: EventChannel.EventSink?) {
                    GuardService.eventSink = { o -> events?.success(mapOf(
                        "type" to o.optString("type"),
                        "cancelled" to o.optBoolean("cancelled", false),
                    )) }
                }

                override fun onCancel(args: Any?) {
                    GuardService.eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_GUARD)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startGuard" -> {
                        val i = Intent(this, GuardService::class.java)
                            .putExtra("url", call.argument<String>("url") ?: "")
                        startForegroundService(i)
                        result.success(true)
                    }
                    "stopGuard" -> {
                        stopService(Intent(this, GuardService::class.java))
                        result.success(true)
                    }
                    // 网络探针必须后台执行且带超时；Result 需在主线程回
                    "probeBridge" -> {
                        val host = call.argument<String>("host") ?: ""
                        val port = call.argument<Int>("port") ?: 7777
                        Thread {
                            val ok = probeBridge(host, port)
                            mainHandler.post { result.success(ok) }
                        }.start()
                    }
                    "launchTailscale" -> result.success(launchTailscale())
                    // 语音听写失败引导（复测 #16）：跳系统设置的应用详情页
                    "openAppSettings" -> {
                        try {
                            startActivity(
                                Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                                    .setData(android.net.Uri.fromParts("package", packageName, null))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("open_failed", e.message, null)
                        }
                    }
                    // Antigravity 登录/工作台：Custom Tabs 外部浏览器（Chrome Cookie 全局共享）
                    "launchCustomTab" -> {
                        val url = call.argument<String>("url") ?: ""
                        if (url.isEmpty()) {
                            result.error("bad_args", "url required", null)
                        } else {
                            try {
                                launchCustomTab(url)
                                result.success("launched")
                            } catch (e: Exception) {
                                result.error("launch_failed", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 审批通知快捷操作：show/cancel 由 Dart 下发；respond 由通知广播回投
        val approvalChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ApprovalNotify.METHOD_CHANNEL)
        ApprovalNotify.dartChannel = approvalChannel
        approvalChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    val args = call.arguments<Map<*, *>>() ?: emptyMap<Any, Any>()
                    ApprovalNotify.show(this, args)
                    result.success(true)
                }
                "cancel" -> {
                    ApprovalNotify.cancel(this, call.argument<String>("requestId") ?: "")
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // 回复完成通知（复测 #12）：应用后台时 Dart 侧 CompletionNotify 下发 show
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ReplyNotify.METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "show" -> {
                        val args = call.arguments<Map<*, *>>() ?: emptyMap<Any, Any>()
                        ReplyNotify.show(this, args)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        // 引擎销毁后静态 sink 必须清空，防泄漏与跨引擎回调
        GuardService.eventSink = null
        ApprovalNotify.dartChannel = null
        super.onDestroy()
    }

    // ---------- 桥探针（legacy probeBridge 同款） ----------

    /** 任何 HTTP 响应码（含 404）都证明隧道已通，仅 IOException = 不可达。 */
    private fun probeBridge(host: String, port: Int): Boolean {
        if (host.isEmpty()) return false
        return try {
            val c = URL("http://$host:$port").openConnection() as HttpURLConnection
            c.connectTimeout = PROBE_TIMEOUT_MS
            c.readTimeout = PROBE_TIMEOUT_MS
            c.requestMethod = "HEAD"
            c.responseCode
            c.disconnect()
            true
        } catch (e: Exception) {
            false
        }
    }

    // ---------- Custom Tabs（Antigravity 登录/工作台） ----------

    /** 打开 Custom Tabs；无浏览器时抛 ActivityNotFoundException 由调用方转错误。 */
    private fun launchCustomTab(url: String) {
        val intent = androidx.browser.customtabs.CustomTabsIntent.Builder()
            .setShowTitle(true)
            .build()
        intent.intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        intent.launchUrl(this, android.net.Uri.parse(url))
    }

    // ---------- Tailscale 拉起（legacy launchTailscale 同款） ----------

    /** @return "launched:<pkg>" 或 "missing" */
    private fun launchTailscale(): String {
        for (pkg in TS_PACKAGES) {
            val i = packageManager.getLaunchIntentForPackage(pkg)
            if (i != null) {
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(i)
                Toast.makeText(this, "连接后回到守岸人", Toast.LENGTH_LONG).show()
                return "launched:$pkg"
            }
        }
        Toast.makeText(this, "未检测到 Tailscale，请先安装", Toast.LENGTH_LONG).show()
        return "missing"
    }

    // ---------- 权限（legacy requestNotifPermission 同款） ----------

    private fun requestNotifPermission() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }
}
