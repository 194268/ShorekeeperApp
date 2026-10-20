package com.shorekeeper.app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.media.AudioAttributes;
import android.media.RingtoneManager;
import android.os.IBinder;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/**
 * M3 前台服务 — SSE 守听 + 回复完成通知 + 海岸状态
 * v0.3.1: 通知渠道版本化v2(渠道属性一次创建永久固化,升级必须换ID)
 *        +显式声音URI+震动节奏+CATEGORY_MESSAGE+PRIORITY兼容
 */
public class KeepAliveService extends Service {

    private static final String STATUS_CHANNEL = "shorekeeper_status";
    // v2: 旧ID shorekeeper_alerts 的属性已被系统固化,新ID携带完整打扰申请
    private static final String ALERT_CHANNEL = "shorekeeper_alerts_v2";
    private static final String ALERT_CHANNEL_LEGACY = "shorekeeper_alerts";
    private static final int STATUS_NOTIF_ID = 1;
    private static final int ALERT_NOTIF_ID = 2;
    private static final String EVENTS_URL = "http://100.102.28.66:7777/api/events";

    private Thread sseThread;
    private volatile boolean running = true;
    private volatile boolean online = false;
    private long backoffMs = 3000;
    private NotificationManager nm;

    @Override
    public void onCreate() {
        super.onCreate();
        nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (android.os.Build.VERSION.SDK_INT >= 26) {
            NotificationChannel status = new NotificationChannel(
                    STATUS_CHANNEL, "海岸状态", NotificationManager.IMPORTANCE_LOW);

            NotificationChannel alerts = new NotificationChannel(
                    ALERT_CHANNEL, "回复提醒", NotificationManager.IMPORTANCE_HIGH);
            // 显式申请: 声音+震动+锁屏可见——ColorOS等OEM对侧载应用默认静默,渠道自带完整属性更易被尊重
            alerts.setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
                    new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build());
            alerts.enableVibration(true);
            alerts.setVibrationPattern(new long[]{0, 400, 200, 400});
            alerts.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            nm.createNotificationChannel(status);
            nm.createNotificationChannel(alerts);
            // 清理被固化的旧渠道,避免设置页出现两条"回复提醒"
            nm.deleteNotificationChannel(ALERT_CHANNEL_LEGACY);
        }
        startForeground(STATUS_NOTIF_ID, buildStatusNotif("守望中 — 正在连接海岸…"));
        sseThread = new Thread(this::sseLoop, "shorekeeper-sse");
        sseThread.start();
    }

    // ---------- SSE 主循环 ----------

    private void sseLoop() {
        while (running) {
            HttpURLConnection conn = null;
            try {
                conn = (HttpURLConnection) new URL(EVENTS_URL).openConnection();
                conn.setConnectTimeout(8000);
                conn.setReadTimeout(60000); // NAT静默掐线保险丝:60s无数据=断线
                conn.setRequestProperty("Accept", "text/event-stream");

                int code = conn.getResponseCode();
                if (code != 200) {
                    setOnline(false);
                    sleepBackoff();
                    continue;
                }
                setOnline(true);
                backoffMs = 3000; // 连接成功,退避归零

                BufferedReader reader = new BufferedReader(
                        new InputStreamReader(conn.getInputStream(), StandardCharsets.UTF_8));
                String line;
                String event = null;
                StringBuilder data = new StringBuilder();
                // SSE帧: event:行 data:行 空行=事件边界; retry:/注释行忽略
                while (running && (line = reader.readLine()) != null) {
                    if (line.isEmpty()) {
                        if (event != null && data.length() > 0) {
                            handleEvent(event, data.toString());
                        }
                        event = null;
                        data.setLength(0);
                    } else if (line.startsWith("event:")) {
                        event = line.substring(6).trim();
                    } else if (line.startsWith("data:")) {
                        data.append(line.substring(5).trim());
                    }
                }
                setOnline(false); // 流正常结束=服务端关闭
            } catch (Exception e) {
                setOnline(false);
            } finally {
                if (conn != null) conn.disconnect();
            }
            if (running) sleepBackoff();
        }
    }

    private void handleEvent(String event, String data) {
        if (!"chat-end".equals(event)) return; // chat-delta/history不扰民
        String reason = "";
        try {
            JSONObject j = new JSONObject(data);
            reason = j.optString("reason", "");
        } catch (Exception ignored) {}
        boolean cancelled = "cancelled_by_user".equals(reason);
        if (!MainActivity.isForeground) {
            postAlert(cancelled ? "生成已中止" : "回复已完成，点击回到海岸");
        }
    }

    // ---------- 通知 ----------

    private void postAlert(String text) {
        Intent open = new Intent(this, MainActivity.class);
        open.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent pi = PendingIntent.getActivity(this, 0, open,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        Notification.Builder b = (android.os.Build.VERSION.SDK_INT >= 26)
                ? new Notification.Builder(this, ALERT_CHANNEL)
                : new Notification.Builder(this);
        b.setContentTitle("守岸人")
         .setContentText(text)
         .setSmallIcon(R.drawable.ic_launcher)
         .setContentIntent(pi)
         .setAutoCancel(true)
         .setCategory(Notification.CATEGORY_MESSAGE)      // 按消息类呈现,部分OEM据此放行横幅
         .setPriority(Notification.PRIORITY_HIGH);        // <26主判据;部分OEM在26+仍参考
        nm.notify(ALERT_NOTIF_ID, b.build());
    }

    private Notification buildStatusNotif(String text) {
        Notification.Builder b = (android.os.Build.VERSION.SDK_INT >= 26)
                ? new Notification.Builder(this, STATUS_CHANNEL)
                : new Notification.Builder(this);
        b.setContentTitle("守岸人")
         .setContentText(text)
         .setSmallIcon(R.drawable.ic_launcher)
         .setOngoing(true);
        return b.build();
    }

    private void setOnline(boolean ok) {
        if (online != ok) {
            online = ok;
            nm.notify(STATUS_NOTIF_ID, buildStatusNotif(
                    ok ? "海岸在线 — 桥连接正常" : "海岸沉默 — 等待 Tailscale"));
        }
    }

    private void sleepBackoff() {
        try {
            Thread.sleep(backoffMs);
            backoffMs = Math.min(backoffMs * 2, 30000); // 3s→6s→…→30s封顶
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        running = false;
        if (sseThread != null) sseThread.interrupt();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}