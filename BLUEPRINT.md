# ShorekeeperApp 工程蓝图 v0.1
## 定位
桥(ShorekeeperWeb)的原生Android壳——WebView复用现有UI,原生器官补完WebView长不出的能力。
## 架构决策(已定)
- 壳层: Android WebView 加载 http://100.102.28.66:7777 (Tailscale永久坐标)
- 不复刻VCPChat: 桥已实现会话/编辑/话题持久化,壳只负责容器与保活
- 数据主权留在PC: history/日记/图床全在PC磁盘,App是视图不是数据库
## 里程碑
- M0 骨架: gradle工程+MainActivity+WebView加载桥
- M1 保活: 前台服务+常驻通知(对抗Android后台冻结)
- M2 网络韧性: Tailscale状态检测+断线重连页
- M3 通知: 桥侧SSE/WebSocket推送→原生通知(需桥侧配合)
## 目录规划
app/src/main/java/com/shorekeeper/app/
  MainActivity.java (WebView容器)
  KeepAliveService.java (前台服务,M1)
  NetworkGuard.java (M2)
## 环境要求
JDK17 + gradle / Android Studio;真机需Tailscale在线;侧载APK,不做商店分发
## 风险
WebView后台冻结→M1解; 7777仅Tailnet可达→依赖Tailscale
创建: 2026-10-20 13:15 守岸人(毒株案终审日)