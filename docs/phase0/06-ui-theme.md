# Phase 0 · 交付物 7 —「数据流 / 海浪」主题 UI 设计草案

> 原则：素材零外部依赖——全部用 CustomPainter / FragmentProgram 现场生成；性能铁律继承 dsh-Go（只有 chrome/sheet 真模糊）。

## 1. 色彩 Token（OceanDesignTokens，Dart 常量表）

```dart
class OceanTokens {
  // ---- 浅色（海沫白 → 浅天蓝） ----
  static const bgTopLight    = Color(0xFFF0FDFA); // 海沫白
  static const bgBottomLight = Color(0xFFE0F2FE); // 浅天蓝
  static const accentLight   = Color(0xFF14B8A6); // 青绿
  static const accent2Light  = Color(0xFF3B82F6); // 海蓝
  // ---- 深色（深海夜 → 暗海蓝） ----
  static const bgTopDark     = Color(0xFF0F172A);
  static const bgBottomDark  = Color(0xFF1E293B);
  static const accentDark    = Color(0xFF5EEAD4); // 亮青
  static const accent2Dark   = Color(0xFF60A5FA); // 亮蓝
  // ---- 状态色（双主题共用） ----
  static const stateConnecting = Color(0xFFF59E0B); // 琥珀：波浪脉冲
  static const stateConnected  = Color(0xFF14B8A6); // 青绿：平静水面
  static const stateBroken     = Color(0xFFF87171); // 珊瑚红：波纹断裂
  // ---- 玻璃（dsh-Go 参数向蓝绿偏移） ----
  // 浅色: chrome fill white .70 blur18 sat1.3 / sheet .82 blur24 / card .62 / pill .55
  // 深色: chrome fill #0F172A@.72 / sheet @.86 / card white@.05 / pill white@.06
  // hairline: 浅 ink@.08 rim white@.85 ｜ 深 white@.09 —— 全部 tint 向 teal 偏移 3%
}
```

Material `ColorScheme.fromSeed(seed: accent, brightness: …)` 只做兜底，**所有界面组件读 OceanTokens**；代码块高亮主题双份（浅：teal-tinged light；深：one-dark-pro 蓝绿化）。

## 2. 背景实现：三层栈（`WaveBackdrop`）

```
Stack(
  IgnorePointer > RepaintBoundary > CustomPaint(_WavePainter),   // ① 波浪场
  IgnorePointer > CustomPaint(_DataStreamPainter),              // ② 数据流线
  BackdropFilter(blur 8) 仅在浅色模式下作为雾罩                  // ③ 雾罩(可选)
)
```

- **① 波浪场**：`CustomPainter` 绘 3-4 层正弦叠加波（amp = pitch×0.16, pitch 32dp，steps 24——dsh-Go 数值），每层用 `LinearGradient`（bgTop→bgBottom→accent 5% tint）填充；相位随 `time` 缓慢漂移
- **② 数据流线**：4-6 条沿贝塞尔路径的发光虚线（`PathMetrics.extractPath` + dash），模拟"数据包"沿线移动，透明度 0.06-0.14（克制，不干扰阅读）
- **动效节流**：Ticker 手动节流 30fps（34ms 间隔，agy-go 实证参数），`RepaintBoundary` 隔离重建；**对话滚动时暂停波动动画**（侦测 ScrollNotification）
- **进阶（Phase 4）**：`shaders/ocean_wave.frag` FragmentProgram（fBm 波面 + 色散），保留 Canvas 版本作为低端机回退——agy-go 同款双轨策略

## 3. 组件规范

| 组件 | 规格 |
|---|---|
| 连接状态指示 | 波浪脉冲=连接中（3 圈扩散环，琥珀，600ms 周期）；平静水面=已连接（单层微光 + 1 次呼吸/3s）；波纹断裂=断开（断线波纹线 + 珊瑚红，动画一次性后静止） |
| 统一会话卡片 | 左 44dp 平台图标圆徽（DSH=深海蓝鲸尾 / ZCode=青绿六边形 / AG=亮蓝星环，自绘 SVG path）；标题 + 来源角标 + 最后活跃时间 + 状态胶囊；**卡片底部 2dp 渐变细线（accent→transparent）微光流动 = "数据在流"**；等待审批的卡片顶部加 2dp 琥珀光带 |
| 审批卡片 | 顶部 6dp 海浪纹理装饰条（sin 波形 path，风险等级调色：low=青绿/medium=海蓝/high=深靛+红缘）；工具名 mono 字体 + 参数摘要折叠（≤3 行）；按钮：允许(实心 teal)/始终允许(描边)/拒绝(描边红)；到达时系统通知 + 通知栏快捷动作（允许/拒绝 → 深链回 App） |
| 输入框 | 底部悬浮胶囊（pill tier 玻璃）；聚焦时 hairline 边框跑 200ms/圈 的渐变流光（`Gradient.increment` 平移）；未聚焦时静态 |
| 侧栏 | 竖屏默认收起；打开时 sheet tier 玻璃 + 右缘 1dp 渐变光缝；点空白/返回键收起 |
| 气泡 | 宽度自适应（≤0.86 屏宽）；长文换行；代码块横向滚动 + 右上角复制按钮（mono 字体 JetBrainsMono subset） |
| 平台角标色 | DSH=accent2Light 深 / ZCode=accent / AG=accent2Dark——三平台在同色系内以色相区分，不引入第四色相 |

## 4. 图标与动效

- 图标：Material Symbols Rounded 线性圆角风格 + 自绘平台徽标（`CustomPainter` path，不引第三方图标库）
- 动效：全部 `AnimationController` + `CurvedAnimation`（easeOutCubic 主曲线）；页面过渡：海浪推挤式（旧页 down 8dp + 新页上浮 fade 250ms）
- 字体：HarmonyOS Sans SC subset（中文）+ JetBrainsMono（代码）；不引 web 字体，全走 asset

## 5. 性能红线（验收标准）

1. 长会话列表（500+ 卡片）滚动 60fps——card/pill 不用 BackdropFilter
2. 波动背景在低端机（4 核 A53）≤ 4ms/frame——30fps 节流 + RepaintBoundary + 滚动暂停
3. 主题切换（深浅）无重建闪烁——token 全走 ThemeExtension
