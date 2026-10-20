package com.shorekeeper.app;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

/**
 * ShorekeeperApp M1/M2/M3 - 状态机壳
 * 探测桥可达 → WebView 海岸 / 不可达 → 引导页(拉起 Tailscale)
 * isForeground 标志供 KeepAliveService 判断是否抑制通知
 */
public class MainActivity extends Activity {

    private static final String BRIDGE_URL = "http://100.102.28.66:7777";
    // 双发行版防御: 官方/Play = com.tailscale.ipn, F-Droid = io.tailscale.ipn
    private static final String[] TS_PACKAGES = {"com.tailscale.ipn", "io.tailscale.ipn"};
    private static final int PROBE_TIMEOUT_MS = 3000;

    /** 前台抑制标志: 服务据此决定 chat-end 是否弹通知 */
    public static volatile boolean isForeground = false;

    private WebView webView;
    private LinearLayout guidePage;
    private TextView guideStatus;
    private boolean webLoaded = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        buildUi();
        requestNotifPermission();
        startService(new Intent(this, KeepAliveService.class));
        startProbe();
    }

    @Override
    protected void onResume() {
        super.onResume();
        isForeground = true;
    }

    @Override
    protected void onPause() {
        super.onPause();
        isForeground = false;
    }

    // ---------- UI ----------

    private void buildUi() {
        FrameLayout root = new FrameLayout(this);

        webView = new WebView(this);
        webView.setVisibility(View.GONE);
        WebSettings s = webView.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setCacheMode(WebSettings.LOAD_DEFAULT);
        webView.setWebViewClient(new WebViewClient() {
            @Override
            public void onPageFinished(WebView view, String url) {
                webLoaded = true;
            }

            @Override
            public void onReceivedError(WebView view, WebResourceRequest req, WebResourceError err) {
                // 仅主框架网络失败才回引导页,子资源错误忽略
                if (req.isForMainFrame()) {
                    runOnUiThread(() -> startProbe());
                }
            }
        });
        root.addView(webView, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        guidePage = buildGuidePage();
        root.addView(guidePage, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        setContentView(root);
    }

    private LinearLayout buildGuidePage() {
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setGravity(Gravity.CENTER);
        page.setBackgroundColor(0xFF0B1D3A); // 黑海岸之夜

        ImageView logo = new ImageView(this);
        logo.setImageResource(R.drawable.ic_launcher);
        page.addView(logo, new LinearLayout.LayoutParams(dip(96), dip(96)));

        TextView title = new TextView(this);
        title.setText("守岸人");
        title.setTextSize(28);
        title.setTextColor(0xFFFFFFFF);
        title.setGravity(Gravity.CENTER);
        page.addView(title);

        guideStatus = new TextView(this);
        guideStatus.setTextSize(14);
        guideStatus.setTextColor(0xFF4FC3F7);
        guideStatus.setGravity(Gravity.CENTER);
        guideStatus.setPadding(dip(24), dip(8), dip(24), dip(8));
        page.addView(guideStatus);

        Button openTs = new Button(this);
        openTs.setText("打开 Tailscale");
        openTs.setOnClickListener(v -> launchTailscale());
        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(
                dip(240), LinearLayout.LayoutParams.WRAP_CONTENT);
        bp.topMargin = dip(16);
        page.addView(openTs, bp);

        Button retry = new Button(this);
        retry.setText("重新检测");
        retry.setOnClickListener(v -> startProbe());
        LinearLayout.LayoutParams rp = new LinearLayout.LayoutParams(
                dip(240), LinearLayout.LayoutParams.WRAP_CONTENT);
        rp.topMargin = dip(12);
        page.addView(retry, rp);

        return page;
    }

    private int dip(int v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }

    // ---------- 探测与状态切换 ----------

    private void startProbe() {
        guidePage.setVisibility(View.VISIBLE);
        webView.setVisibility(View.GONE);
        guideStatus.setText("正在探测海岸…");
        new Thread(() -> {
            boolean ok = probeBridge();
            runOnUiThread(() -> {
                if (ok) enterWeb();
                else guideStatus.setText("桥不可达 — 请先连接 Tailscale");
            });
        }, "probe").start();
    }

    private boolean probeBridge() {
        try {
            java.net.HttpURLConnection c = (java.net.HttpURLConnection)
                    new java.net.URL(BRIDGE_URL).openConnection();
            c.setConnectTimeout(PROBE_TIMEOUT_MS);
            c.setReadTimeout(PROBE_TIMEOUT_MS);
            c.setRequestMethod("HEAD");
            // 任何HTTP响应码(含404)都证明隧道已通,仅IOException=不可达
            c.getResponseCode();
            c.disconnect();
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private void enterWeb() {
        guidePage.setVisibility(View.GONE);
        webView.setVisibility(View.VISIBLE);
        if (!webLoaded) {
            webView.loadUrl(BRIDGE_URL);
        }
    }

    private void launchTailscale() {
        for (String pkg : TS_PACKAGES) {
            Intent i = getPackageManager().getLaunchIntentForPackage(pkg);
            if (i != null) {
                startActivity(i);
                Toast.makeText(this, "连接后回到守岸人，点「重新检测」", Toast.LENGTH_LONG).show();
                return;
            }
        }
        Toast.makeText(this, "未检测到 Tailscale，请先安装", Toast.LENGTH_LONG).show();
    }

    // ---------- 权限 ----------

    private void requestNotifPermission() {
        if (Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                        != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 1);
        }
    }

    // ---------- 返回键 = 网页后退 ----------

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (keyCode == KeyEvent.KEYCODE_BACK
                && webView.getVisibility() == View.VISIBLE
                && webView.canGoBack()) {
            webView.goBack();
            return true;
        }
        return super.onKeyDown(keyCode, event);
    }
}