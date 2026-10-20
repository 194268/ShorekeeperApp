package com.shorekeeper.app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Intent;
import android.os.IBinder;

/**
 * M1 前台服务 — 保进程 + 桥状态监控 + 常驻通知
 * M3 将把 SSE 事件流从 WebView 迁入本服务,实现切后台仍可收 chat-end 通知
 */
public class KeepAliveService extends Service {

    private static final String CHANNEL_ID = "shorekeeper_status";
    private static final int NOTIF_ID = 1;
    private static final String BRIDGE_URL = "http://100.102.28.66:7777";
    private static final long PROBE_INTERVAL_MS = 10000;

    private Thread worker;
    private volatile boolean running = true;
    private volatile Boolean lastOk = null; // null=尚未探测
    private NotificationManager nm;

    @Override
    public void onCreate() {
        super.onCreate();
        nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (android.os.Build.VERSION.SDK_INT >= 26) {
            NotificationChannel ch = new NotificationChannel(
                    CHANNEL_ID, "海岸状态", NotificationManager.IMPORTANCE_LOW);
            nm.createNotificationChannel(ch);
        }
        startForeground(NOTIF_ID, buildNotif("守望中 — 正在探测海岸…"));
        worker = new Thread(this::loop, "shorekeeper-heartbeat");
        worker.start();
    }

    private void loop() {
        while (running) {
            boolean ok = probe();
            if (lastOk == null || lastOk != ok) {
                lastOk = ok;
                updateNotif(ok ? "海岸在线 — 桥连接正常"
                               : "海岸沉默 — 等待 Tailscale");
            }
            try {
                Thread.sleep(PROBE_INTERVAL_MS);
            } catch (InterruptedException e) {
                return;
            }
        }
    }

    private boolean probe() {
        try {
            java.net.HttpURLConnection c = (java.net.HttpURLConnection)
                    new java.net.URL(BRIDGE_URL).openConnection();
            c.setConnectTimeout(3000);
            c.setReadTimeout(3000);
            c.setRequestMethod("HEAD");
            c.getResponseCode();
            c.disconnect();
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private Notification buildNotif(String text) {
        Notification.Builder b = (android.os.Build.VERSION.SDK_INT >= 26)
                ? new Notification.Builder(this, CHANNEL_ID)
                : new Notification.Builder(this);
        b.setContentTitle("守岸人")
         .setContentText(text)
         .setSmallIcon(R.drawable.ic_launcher)
         .setOngoing(true);
        return b.build();
    }

    private void updateNotif(String text) {
        nm.notify(NOTIF_ID, buildNotif(text));
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        running = false;
        if (worker != null) worker.interrupt();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}