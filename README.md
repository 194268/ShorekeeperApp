# ShorekeeperApp

守岸人的 Android 壳 —— WebView 复用 ShorekeeperWeb 桥（http://100.102.28.66:7777，Tailscale）。

## 构建方式
GitHub Actions 云端编译（.github/workflows/build.yml）：
- 推送到 main 即触发，或在 Actions 页手动触发（workflow_dispatch）
- 产物：Actions 运行页 Artifacts 下载 `shorekeeper-app-debug` APK，侧载安装
- 本地无需任何 Android 工具链

## 里程碑
- M0 壳：MainActivity + WebView 加载桥（当前阶段）
- M1 保活：前台服务 + 常驻通知
- M2 韧性：Tailscale 断线检测 + 重连页
- M3 通知：桥侧推送 → 原生通知

## 设计原则
零 androidx 依赖 —— 纯 android.app API，CI 构建快且几乎不会因依赖解析失败。
数据主权在 PC：App 是视图，不是数据库。