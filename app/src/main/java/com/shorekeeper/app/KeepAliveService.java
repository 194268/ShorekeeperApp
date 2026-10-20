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

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/**
 * M3.2 前台服务 — SSE 守听 + 回复完成通知 + 断线补课
 * v0.3.2: ①history重连补发(断线期间错过chat-end的回复,重连后对比末条消息补通知)
 *        ②onTaskRemoved自愈+stopWithTask=false(对抗任务卡滑掉连坐杀)
 *        ③singleTask配合,点通知秒回
 */
public class KeepAliveService extends Service {

    private static final String STATUS_CHANNEL = "shorekeeper_status";
    private static final String ALERT_CHANNEL = "shorekeeper_alerts_v2";
    private static final String ALERT_CHANNEL_LEGACY = "shorekeeper_alerts";
    private static final int STATUS_NOTIF_ID = 1;
    private static final int ALERT_NOTIF_ID = 2;
    private static final String EVENTS_URL = "http://100.102.28.66:7777/api/events";

    private Thread sseThread;
    private volatile boolean running = true;
    private volatile boolean online = false;
    private long backoffMs = 3000;

    // 断线补课状态
    private String lastMsgId = null;              // 上次见过的末条消息id
    private boolean firstHistoryAfterReconnect = false; // 重连后首条history标记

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
                conn.setReadTimeout(60000); // NAT静默掐线保险丝
                conn.setRequestProperty("Accept", "text/event-stream");

                int code = conn.getResponseCode();
                if (code != 200) {
                    setOnline(false);
                    sleepBackoff();
                    continue;
                }
                setOnline(true);
                backoffMs = 3000;
                firstHistoryAfterReconnect = true; // 桥将在连接后即推全量history→补课窗口

                BufferedReader reader = new BufferedReader(
                        new InputStreamReader(conn.getInputStream(), StandardCharsets.UTF_8));
                String line;
                String event = null;
                StringBuilder data = new StringBuilder();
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
                setOnline(false);
            } catch (Exception e) {
                setOnline(false);
            } finally {
                if (conn != null) conn.disconnect();
            }
            if (running) sleepBackoff();
        }
    }

    private void handleEvent(String event, String data) {
        if ("chat-end".equals(event)) {
            String reason = "";
            try {
                JSONObject j = new JSONObject(data);
                reason = j.optString("reason", "");
            } catch (Exception ignored) {}
            boolean cancelled = "cancelled_by_user".equals(reason);
            if (!MainActivity.isForeground) {
                postAlert(cancelled ? "生成已中止" : "回复已完成，点击回到海岸");
            }
        } else if ("history".equals(event)) {
            handleHistory(data);
        }
        // chat-delta 不扰民
    }

    /**
     * 断线补课: 重连后首条history里,若末条消息是新的assistant回复且App在后台,
     * 补发通知(救回深度休眠断网期间错过的chat-end)。
     * 在线期间的history推送(如PC端聊天触发)只更新游标不通知——保持chat-end语义纯净。
     */
    private void handleHistory(String data) {
        try {
            JSONObject j = new JSONObject(data);
            JSONArray msgs = j.optJSONArray("messages");
            if (msgs == null || msgs.length() == 0) return;
            JSONObject last = msgs.getJSONObject(msgs.length() - 1);
            String id = last.optString("id", "");
            if (id.isEmpty()) return;

            boolean isCatchUp = firstHistoryAfterReconnect;
            firstHistoryAfterReconnect = false;

            if (lastMsgId != null && !id.equals(lastMsgId)
                    && isCatchUp
                    && "assistant".equals(last.optString("role", ""))
                    && !MainActivity.isForeground) {
                postAlert("回复已完成，点击回到海岸");
            }
            lastMsgId = id;
        } catch (Exception ignored) {
            // 解析失败宁可漏报不可误报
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
         .setCategory(Notification.CATEGORY_MESSAGE)
         .setPriority(Notification.PRIORITY_HIGH);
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
            backoffMs = Math.min(backoffMs * 2, 30000);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    /** 任务卡被滑掉时自愈重启(与Manifest stopWithTask=false双保险) */
    @Override
    public void onTaskRemoved(Intent rootIntent) {
        Intent restart = new Intent(this, KeepAliveService.class);
        if (android.os.Build.VERSION.SDK_INT >= 26) {
            startForegroundService(restart);
        } else {
            startService(restart);
        }
        super.onTaskRemoved(rootIntent);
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