# Phase 0/4 补充 · ZCode z.ai OAuth 登录 ground truth（2026-12-20 现场提取）

> 来源：zcode.z.ai 官方 Web 远控前端 bundle 现场抓取（`/remote/v4/latest/assets/index-B-ilXaCQ.js`，4.8MB，
> 生产模式 env 已内联）。全部为官方客户端自身代码，非猜测。

## 1. OAuth 端点与参数（生产实测值）

| 项 | 值 |
|---|---|
| authorize | `https://chat.z.ai/api/oauth/authorize`（`VITE_ZAI_OAUTH_ORIGIN` 默认 `https://chat.z.ai`） |
| authorize 参数 | `redirect_uri`, `response_type=code`, `client_id`, `state`（无 PKCE：bundle 全文无 code_verifier/code_challenge） |
| client_id | `client_P8X5CMWmlaRO9gyO-KSqtg`（`VITE_ZAI_OAUTH_CLIENT_ID` 默认值） |
| redirect_uri | `https://zcode.z.ai/web-remote/callback`（wae() 构建 webRemoteCallbackUrl；页面路由集合 `R0t={/web-remote/callback, /cn/share/callback, /share/callback}`） |
| token 交换 | `POST https://zcode.z.ai/api/v1/oauth/token`，`Content-Type: application/json` |
| 交换 body | `{"provider":"zai","code":"<code>","redirect_uri":"<redirectUri>","state":"<state>"}`（provider 另有 `bigmodel`） |
| 交换响应 | `{code:0, data:{token, zai:{access_token}, user:{id,username,displayName}, expires_in}}` |
| relay 用的 JWT | **`data.token`**（浏览器 localStorage 键 `zcodejwttoken`） |
| 交换失败 | `code!==0` + `msg`；HTTP 非 2xx 抛 "OAuth token exchange failed with HTTP n" |

原始引文（bundle 内）：
```
async exchangeToken(e){let t=e.provider??`zai`,n=await fetch(this.config.tokenUrl,{method:`POST`,
headers:{"Content-Type":`application/json`},body:JSON.stringify({provider:t,code:e.code,
redirect_uri:e.redirectUri??this.config.redirectUri,state:e.state})});...return M0t(await n.json(),this.now,t)}
function M0t(e,t,n){if(e.code!==0)throw Error(e.msg?.trim()||`OAuth token exchange failed`);
let r=e.data?.token?.trim();if(!r)throw Error(`Token exchange response missing data.token`);
let i=(n===`bigmodel`?e.data?.bigmodel?.access_token:e.data?.zai?.access_token)?.trim();...}
buildAuthorize: ...redirect_uri:t,response_type:`code`,client_id:this.config.clientId,state:e.state...
```

## 2. 移动端登录路径设计（依据上述事实）

1. **主路径（App 内 WebView）**：WebView 加载 authorize URL → 用户在 z.ai 登录页完成登录
   （邮箱/手机号直接可用；**若选 Google SSO 会被 disallowed_useragent 拦**，UI 需提示改用
   邮箱/手机号，或走粘贴 JWT 兜底——人工步骤记录不硬闯）→ 重定向到
   `/web-remote/callback?state=&code=` 时 WebViewClient 拦截 URL，取 `code`+`state`
   → **Dart 直接执行 exchangeToken**（上面端点）→ `data.token` 即 relay JWT。
2. **兜底路径（粘贴 JWT）**：任何已登录浏览器 localStorage 键 `zcodejwttoken`
   粘贴注入（`injectJwt`），跳过人工 WebView。
3. JWT 加密持久化（vault `zcode/<deviceId>/jwt`）；多设备各自独立。
4. terminal token（60s 一次性）仍每次 `POST /api/v1/remote/token`（Bearer = data.token）现取现用。

## 3. 其他现场事实

- `zcode.z.ai/remote/v4?sid=x&mid=y` 匿名 200（SPA 壳公开）；配对 URL 无需预登录即可加载。
- antigravity.google.com 本网络不可达（connect 失败，000）——AG 现场抓包在当前网络环境不可行，记录为环境阻塞。
- 桌面端的 `startOAuthWithPolling` 走 Electron IPC deep link（`oauthService=Gu.toService(e.getChannel(...))`），
  非公开 HTTP 端点，移动端不可复用。

## 复测记录（2026-12-21）

`tool/zcode_live_probe.dart bootstrap`：JWT 有效（255 字符 2 dots）→ terminal token 获取 ✅ → relay WSS 连接 ✅ → auth_ack ✅，但 `pair_status=waiting` → 45s 观察 → `KICKED`。与上批一致：**同一配对已有其他终端在线**（浏览器网页远控或手机 Zemote），需关闭其他远控页面后从桌面端重新生成配对再测。已通部分（token/WS/auth）不受影响。
