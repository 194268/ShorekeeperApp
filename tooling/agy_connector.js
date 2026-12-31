#!/usr/bin/env node
/**
 * 守岸人 PC 端薄连接器（复测 #15 项 6 引入；#16/#17 演进）—— 把 Antigravity CLI
 * （`agy acp`）桥接到手机 App。docs/phase0/14 §6 线协议的单文件零依赖实现
 * （Node ≥ 16，仅用内置模块：http / crypto / child_process / fs / os / path）。
 *
 * 职责边界（App 无法在 PC 上启动进程——这是唯一硬边界，见 doc 14 §7）：
 *   1. spawn `agy acp`（ACP v1，JSON-RPC 2.0 over stdin/stdout，换行分帧）
 *   2. 把 ACP 事件翻成 JSON 帧经 WebSocket 推给 App（Tailscale/LAN 直连）
 *   3. 审批请求转发（ACP session/request_permission → approval 帧 → 应答回注）
 *   4. 执行模式/配置切换（session/set_mode、session/set_config_option）
 *   5. 额度上报（`agy usage --json` 轮询，best-effort）
 *
 * ── 复测 #17（本轮）变更 ─────────────────────────────────────────────
 * A. **固定 token（项 2）**：token 首次启动生成后持久化到
 *    `%USERPROFILE%\.shorekeeper\agy-connector.json`，此后每次启动复用同一
 *    token——PC 重启后手机凭已存 token 直接重连，无需重输。
 *    `--rotate-token` 吊销重生成；`--token` 显式指定优先并落盘。
 * B. **模型/思考/模式选择（项 3）**：session/new 与 session/load 的响应里的
 *    `modes`（ACP SessionModeState）与 `configOptions`（ACP SessionConfigOption，
 *    category = mode | model | model_config | thought_level）原样转发为
 *    `session_state` 帧；新增 `set_config` 帧（session/set_config_option，
 *    {sessionId, configId, value}，布尔选项带 type:'boolean'）——App 侧
 *    「模型 · 思考 · 模式」sheet 以回帧刷新。session/update 的
 *    current_mode_update / config_option_update / session_info_update /
 *    usage_update 亦转发。
 * C. **文件上传（项 3）**：prompt 帧可带 attachments[{name,mime,b64}]——
 *    图片 → ACP image 内容块；其余 → ACP embedded resource 块（文本内联
 *    text，二进制 blob）——ACP PromptRequest.prompt 本就接受 ContentBlock[]，
 *    资源随消息直达（promptCapabilities 按官方 web 客户端经验默认 image 支持）。
 * D. **会话列表**：session/list 的 SessionInfo 形状（sessionId/cwd/title/
 *    updatedAt ISO8601）逐键解析（旧实现把 ISO 字符串当毫秒数）。
 * E. 多台手机在线时的 approval 应答按「收到该 approval 的同一台」回注，
 *    其余端收 approval_done 收束横幅。
 *
 * 线协议（与 App 侧 AgyConnectorClient 逐帧对齐）：
 *   ws://<host>:<port>/agy   首帧鉴权
 *   → {"type":"auth","token":"..."}          ← {"type":"auth_ok"} / auth_denied
 *   → {"type":"list"}                        ← {"type":"sessions","items":[...]}
 *   → {"type":"new"}                         ← {"type":"session_new","sessionId":"…","modes"?,"configOptions"?}
 *   → {"type":"open","sessionId":"..."}      ← turn 重放帧 + session_state + history_end
 *   → {"type":"prompt","sessionId":"…","text":"…","attachments"?:[{name,mime,b64}]}
 *   → {"type":"interrupt","sessionId":"..."}
 *   → {"type":"set_mode","sessionId":"...","mode":"..."}
 *   → {"type":"set_config","sessionId":"…","configId":"…","value":…,"boolean"?}
 *   → {"type":"approval_answer","id":"...","optionId":"..."}
 *   ← {"type":"turn","sessionId":"...","kind":"user|text|thinking|step|system","text":"..."}
 *   ← {"type":"turn_end","sessionId":"...","stopReason"?}
 *   ← {"type":"history_end","sessionId":"..."}
 *   ← {"type":"session_state","sessionId":"…","modes"?:{currentModeId,availableModes},"configOptions"?:[…]}
 *   ← {"type":"session_title","sessionId":"…","title":"…"}
 *   ← {"type":"approval","id","title","body","options":[{"id","label","kind"}]}
 *   ← {"type":"approval_done","id"}
 *   ← {"type":"usage","fiveHourPct","weekPct","tokens"?}
 *   ← {"type":"error","code","message"}
 *
 * 启动：
 *   node agy_connector.js                     # 0.0.0.0:9471，固定 token（首启生成后持久化）
 *   node agy_connector.js --port 9471 --host 0.0.0.0 --cwd D:\my-project
 *   node agy_connector.js --token 我的口令     # 显式指定（同样落盘）
 *   node agy_connector.js --rotate-token      # 吊销旧 token，重新生成
 *   node agy_connector.js --secret 我们的加密口令
 *   node agy_connector.js --agy "C:\Program Files\Antigravity\agy.exe"
 *
 * App 侧（AG Shell → 连接器卡）：URL = ws://<PC 的 Tailscale IP>:9471/agy，
 * token = 首次启动控制台打印（此后不变）；secret 可选与 --secret 相同。
 *
 * Windows 注意：`agy acp` 在 Windows 下的可用性官方未验证（doc 16 §7）；
 * 若 spawn 失败，本连接器会继续运行并在日志中给出精确错误。
 * 审批超时：ACP 侧通常 10 分钟自动 cancelled——本连接器不代答、绝不静默放行。
 */

'use strict';

const http = require('http');
const crypto = require('crypto');
const { spawn, execFile } = require('child_process');
const path = require('path');
const os = require('os');
const fs = require('fs');

// ---------- CLI 参数 ----------
function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (!a.startsWith('--')) continue;
    const key = a.slice(2);
    const next = argv[i + 1];
    if (next !== undefined && !next.startsWith('--')) { out[key] = next; i++; }
    else out[key] = true;
  }
  return out;
}
const args = parseArgs(process.argv.slice(2));
const PORT = Number(args.port || 9471);
const HOST = args.host || '0.0.0.0';
const AGY = args.agy || 'agy';
const CWD = args.cwd || process.cwd();
const SECRET = typeof args.secret === 'string' && args.secret.length > 0 ? args.secret : null;

// ---------- 固定 token（复测 #17 项 2）：持久化 + 复用 ----------
const CONFIG_DIR = path.join(os.homedir(), '.shorekeeper');
const CONFIG_FILE = path.join(CONFIG_DIR, 'agy-connector.json');

function loadOrCreateToken() {
  // 显式 --token 优先（同时落盘，保持「同一 token 长期有效」语义）
  let persisted = {};
  try {
    persisted = JSON.parse(fs.readFileSync(CONFIG_FILE, 'utf8'));
  } catch (_) { /* 首启无文件 */ }

  if (args['rotate-token']) {
    const fresh = crypto.randomBytes(18).toString('base64url');
    saveConfig({ ...persisted, token: fresh, rotatedAt: new Date().toISOString() });
    log(`token 已吊销重生成 → ${CONFIG_FILE}`);
    return fresh;
  }
  if (typeof args.token === 'string' && args.token.length > 0) {
    if (persisted.token !== args.token) {
      saveConfig({ ...persisted, token: args.token, setAt: new Date().toISOString() });
    }
    return args.token;
  }
  if (typeof persisted.token === 'string' && persisted.token.length > 0) {
    log(`复用已持久化 token（${CONFIG_FILE}）——PC 重启后不变，手机免重输`);
    return persisted.token;
  }
  const fresh = crypto.randomBytes(18).toString('base64url');
  saveConfig({ ...persisted, token: fresh, createdAt: new Date().toISOString() });
  log(`首次启动，token 已生成并持久化 → ${CONFIG_FILE}`);
  return fresh;
}

function saveConfig(cfg) {
  try {
    fs.mkdirSync(CONFIG_DIR, { recursive: true });
    fs.writeFileSync(CONFIG_FILE, JSON.stringify(cfg, null, 2) + '\n', 'utf8');
  } catch (e) {
    log(`配置落盘失败（${e.message}）——token 将只在本进程内有效`);
  }
}

const TOKEN = loadOrCreateToken();

// ---------- 可选 AES-256-GCM ----------
let cipherKey = null;
if (SECRET) {
  // 密钥 = SHA-256("shorekeeper-agy:" + secret)——App 侧（Dart crypto）同式可导。
  cipherKey = crypto.createHash('sha256').update('shorekeeper-agy:' + SECRET, 'utf8').digest();
}
function encryptFrame(obj) {
  if (!cipherKey) return obj;
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv('aes-256-gcm', cipherKey, iv);
  const data = Buffer.concat([c.update(JSON.stringify(obj), 'utf8'), c.final()]);
  return { type: 'enc', iv: iv.toString('base64'), tag: c.getAuthTag().toString('base64'), data: data.toString('base64') };
}
function decryptFrame(msg) {
  let j;
  try { j = JSON.parse(msg); } catch (_) { return null; }
  if (j && j.type === 'enc' && cipherKey) {
    try {
      const d = crypto.createDecipheriv('aes-256-gcm', cipherKey, Buffer.from(j.iv, 'base64'));
      d.setAuthTag(Buffer.from(j.tag, 'base64'));
      const plain = Buffer.concat([d.update(Buffer.from(j.data, 'base64')), d.final()]).toString('utf8');
      return JSON.parse(plain);
    } catch (e) {
      log(`解密失败（secret 不匹配？）：${e.message}`);
      return null;
    }
  }
  // 未加密的明文帧：开启 secret 时拒绝明文（防降级）
  if (cipherKey) { log('收到明文帧但已启用加密——忽略'); return null; }
  return j;
}

function log(msg) {
  console.log(`[agy-connector ${new Date().toISOString().slice(11, 19)}] ${msg}`);
}

// ---------- ACP 子进程（JSON-RPC 2.0 over stdio） ----------
class AcpProcess {
  constructor() {
    this.proc = null;
    this.nextId = 1;
    this.pending = new Map();      // id → {resolve, reject, timer}
    this.onUpdate = null;          // (params) => void     session/update 通知
    this.onPermission = null;      // (id, params) => void session/request_permission 请求
    this.onExit = null;
  }

  start() {
    if (this.proc) return;
    log(`spawn: ${AGY} acp (cwd=${CWD})`);
    this.proc = spawn(AGY, ['acp'], { cwd: CWD, stdio: ['pipe', 'pipe', 'pipe'] });
    let buf = '';
    this.proc.stdout.on('data', (d) => {
      buf += d.toString('utf8');
      let idx;
      while ((idx = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, idx).trim();
        buf = buf.slice(idx + 1);
        if (!line) continue;
        this._handleLine(line);
      }
    });
    this.proc.stderr.on('data', (d) => {
      const t = d.toString('utf8').trim();
      if (t) log(`[agy stderr] ${t.slice(0, 300)}`);
    });
    this.proc.on('exit', (code, signal) => {
      log(`agy acp 退出（code=${code} signal=${signal}）——手机侧的 pending 请求将以错误结束`);
      this.proc = null;
      for (const [, p] of this.pending) {
        clearTimeout(p.timer);
        p.reject(new Error('agy acp 进程已退出'));
      }
      this.pending.clear();
      if (this.onExit) this.onExit();
    });
  }

  _handleLine(line) {
    let msg;
    try { msg = JSON.parse(line); } catch (_) { log(`agy 输出非 JSON：${line.slice(0, 120)}`); return; }
    if (msg.id !== undefined && (msg.result !== undefined || msg.error !== undefined)) {
      const p = this.pending.get(msg.id);
      if (p) {
        this.pending.delete(msg.id);
        clearTimeout(p.timer);
        if (msg.error) p.reject(new Error(msg.error.message || JSON.stringify(msg.error)));
        else p.resolve(msg.result);
      }
      return;
    }
    if (msg.method === 'session/update') {
      if (this.onUpdate) this.onUpdate(msg.params || {});
      return;
    }
    if (msg.method === 'session/request_permission') {
      if (this.onPermission) this.onPermission(msg.id, msg.params || {});
      return;
    }
    // elicitation/create（表单问答）App 暂无渲染面——以 cancel 回绝（绝不
    // 编造答案），回合不至于悬挂。
    if (msg.method === 'elicitation/create') {
      log('elicitation/create（表单问答）→ App 暂不支持，已取消');
      this.answer(msg.id, { action: 'cancel' });
      return;
    }
    // fs/read_text_file 等客户端面请求：记录（可扩展）
    if (msg.method) log(`[agy] ${msg.method}（未处理，已记录）`);
  }

  request(method, params, timeoutMs = 60000) {
    this.start();
    const id = this.nextId++;
    const payload = JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n';
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`${method} 超时（${timeoutMs}ms）`));
      }, timeoutMs);
      this.pending.set(id, { resolve, reject, timer });
      try {
        this.proc.stdin.write(payload);
      } catch (e) {
        clearTimeout(timer);
        this.pending.delete(id);
        reject(e);
      }
    });
  }

  answer(id, result) {
    if (!this.proc) return;
    try {
      this.proc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, result }) + '\n');
    } catch (_) { /* 进程已死 */ }
  }

  dispose() {
    if (this.proc) { try { this.proc.kill(); } catch (_) {} this.proc = null; }
  }
}

const acp = new AcpProcess();
acp.onExit = () => { /* 让下一次 request() 重新 spawn */ };

// ---------- ACP ↔ App 帧翻译 ----------

// session/update 的 update 变体 → turn 帧 kind。user_message_chunk（历史重放
// 里用户自己的消息）也转发——App 端「点开历史会话看到完整内容」靠它。
function updateKind(u) {
  switch (u.sessionUpdate) {
    case 'user_message_chunk': return 'user';
    case 'agent_message_chunk': return 'text';
    case 'agent_thought_chunk': return 'thinking';
    case 'tool_call': return 'step';
    case 'tool_call_update': return 'step';
    default: return null; // plan / usage 等由 sessionStateFrames 另行投影
  }
}

function chunkText(u) {
  const c = u.content || u.chunk || {};
  if (typeof c === 'string') return c;
  if (c && typeof c.text === 'string') return c.text;
  return '';
}

async function ensureInit() {
  await acp.request('initialize', {
    protocolVersion: 1,
    clientCapabilities: { elicitation: { form: {} } },
  }, 20000);
}

// SessionInfo.updatedAt：ISO 8601 字符串或毫秒数（旧实现一律当毫秒——ISO
// 字符串经 Number() 变 NaN 后时间显示为空）。兼容两者。
function updatedAtMs(v) {
  if (v == null) return null;
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  const s = String(v);
  const n = Number(s);
  if (s !== '' && Number.isFinite(n)) return n;
  const t = Date.parse(s);
  return Number.isNaN(t) ? null : t;
}

// session/list → App sessions items（ACP SessionInfo：sessionId/cwd/title/updatedAt）
function normalizeSessions(r) {
  const list = Array.isArray(r) ? r : (r && (r.sessions || r.items)) || [];
  return list.map((s) => ({
    id: s.sessionId || s.id || '',
    title: s.title || s.displayName || s.sessionId || '未命名',
    cwd: s.cwd || '',
    updatedAt: updatedAtMs(s.updatedAt),
  })).filter((s) => s.id);
}

// session/new | session/load 响应 → 会话态帧（modes + configOptions 原样转发）
function sessionStatePayload(sid, r) {
  const payload = { type: 'session_state', sessionId: sid };
  if (r && r.modes) {
    payload.modes = {
      currentModeId: r.modes.currentModeId ?? '',
      availableModes: (r.modes.availableModes || []).map((m) => ({
        id: m.id, name: m.name || m.id, description: m.description ?? null,
      })),
    };
  }
  if (r && Array.isArray(r.configOptions)) payload.configOptions = r.configOptions;
  return payload;
}

/** 短命 agy acp 进程拉列表（doc 14 §4：长命进程的 session/list 会过期） */
async function listViaShortLived() {
  const one = new AcpProcess();
  try {
    one.start();
    await one.request('initialize', {
      protocolVersion: 1,
      clientCapabilities: { elicitation: { form: {} } },
    }, 20000);
    const r = await one.request('session/list', {}, 20000);
    return normalizeSessions(r);
  } finally {
    one.dispose();
  }
}

async function acpListSessions() {
  // 一级：主进程 session/list（最便宜）
  try {
    await ensureInit();
    const r = await acp.request('session/list', {}, 15000);
    const items = normalizeSessions(r);
    if (items.length > 0) return items;
    log('session/list 返回空——尝试短命进程刷新');
  } catch (e) {
    log(`主进程 session/list 不可用（${e.message}）——尝试短命进程`);
  }
  // 二级：短命 agy acp 进程（列表新鲜度兜底）
  try {
    const items = await listViaShortLived();
    if (items.length > 0) {
      log(`短命进程 session/list 成功：${items.length} 条`);
      return items;
    }
  } catch (e) {
    log(`短命进程 session/list 也不可用（${e.message}）`);
  }
  // 三级：本地会话目录扫描（best-effort，doc 14 §4）
  log('退回本地目录扫描');
  return scanLocalSessions();
}

function scanLocalSessions() {
  // Antigravity CLI 会话原生持久化：~/.gemini/antigravity-cli/（doc 14 §4）
  const base = path.join(os.homedir(), '.gemini', 'antigravity-cli');
  const out = [];
  try {
    for (const entry of fs.readdirSync(base)) {
      const full = path.join(base, entry);
      try {
        const st = fs.statSync(full);
        out.push({
          id: entry.replace(/\.(json|jsonl|db)$/i, ''),
          title: entry,
          cwd: '',
          updatedAt: st.mtimeMs,
        });
      } catch (_) { /* 单条失败忽略 */ }
    }
  } catch (_) {
    log('本地会话目录也不可用（~/.gemini/antigravity-cli）——列表为空');
  }
  return out.slice(0, 50);
}

// prompt 附件 → ACP ContentBlock[]（图片 image 块；其余 embedded resource 块：
// 文本内联 text，二进制 blob）。文件本身随消息直达，无需 PC 侧先存在。
function attachmentBlocks(attachments) {
  const blocks = [];
  for (const a of attachments || []) {
    if (!a || typeof a.b64 !== 'string' || !a.b64) continue;
    const mime = String(a.mime || 'application/octet-stream');
    const name = String(a.name || 'attachment');
    const isImage = mime.startsWith('image/');
    if (isImage) {
      blocks.push({ type: 'image', data: a.b64, mimeType: mime, uri: `file:///${name}` });
      continue;
    }
    const buf = Buffer.from(a.b64, 'base64');
    const looksText = mime.startsWith('text/') ||
      /(\+json|\+xml|json|xml|javascript|yaml|toml)$/.test(mime) ||
      buf.subarray(0, 1024).every((b) => b === 9 || b === 10 || b === 13 || (b >= 32 && b !== 127));
    blocks.push({
      type: 'resource',
      resource: looksText
        ? { uri: `file:///${name}`, mimeType: mime, text: buf.toString('utf8') }
        : { uri: `file:///${name}`, mimeType: mime, blob: a.b64 },
    });
    log(`附件 ${name}（${mime}，${buf.length}B → ${looksText ? 'text' : 'blob'} 资源块）`);
  }
  return blocks;
}

// ---------- WebSocket 服务器（RFC6455 最小实现：文本帧 + close/ping/pong） ----------

function guidAccept(key) {
  return crypto.createHash('sha1')
    .update(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11')
    .digest('base64');
}

function encodeTextFrame(str) {
  const payload = Buffer.from(str, 'utf8');
  const len = payload.length;
  let header;
  if (len < 126) {
    header = Buffer.from([0x81, len]);
  } else if (len < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x81; header[1] = 126; header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x81; header[1] = 127; header.writeBigUInt64BE(BigInt(len), 2);
  }
  return Buffer.concat([header, payload]);
}

/** 解析客户端帧（含 mask 解包；返回 {opcode, payload} 列表） */
function decodeFrames(buf) {
  const frames = [];
  let off = 0;
  while (off + 2 <= buf.length) {
    const b0 = buf[off], b1 = buf[off + 1];
    const opcode = b0 & 0x0f;
    const masked = (b1 & 0x80) !== 0;
    let len = b1 & 0x7f;
    off += 2;
    if (len === 126) { if (off + 2 > buf.length) break; len = buf.readUInt16BE(off); off += 2; }
    else if (len === 127) { if (off + 8 > buf.length) break; len = Number(buf.readBigUInt64BE(off)); off += 8; }
    let mask = null;
    if (masked) { if (off + 4 > buf.length) break; mask = buf.slice(off, off + 4); off += 4; }
    if (off + len > buf.length) break;
    let payload = buf.slice(off, off + len);
    off += len;
    if (masked && mask) {
      payload = Buffer.from(payload);
      for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i % 4];
    }
    frames.push({ opcode, payload });
  }
  return frames;
}

const server = http.createServer((req, res) => {
  if (req.url === '/health') { res.writeHead(200); res.end('ok'); return; }
  res.writeHead(404); res.end();
});

/** 已鉴权的 App 连接（同一时刻可多台手机）。 */
const clients = new Set();

function sendTo(client, obj) {
  try { client.socket.send(JSON.stringify(encryptFrame(obj))); } catch (_) {}
}

function broadcast(obj) {
  for (const c of clients) sendTo(c, obj);
}

server.on('upgrade', (req, socket) => {
  const url = req.url || '';
  if (!url.startsWith('/agy')) { socket.destroy(); return; }
  const key = req.headers['sec-websocket-key'];
  if (!key) { socket.destroy(); return; }
  socket.write(
    'HTTP/1.1 101 Switching Protocols\r\n' +
    'Upgrade: websocket\r\n' +
    'Connection: Upgrade\r\n' +
    `Sec-WebSocket-Accept: ${guidAccept(key)}\r\n\r\n`);
  socket.setNoDelay(true);

  const client = {
    socket,
    authed: false,
    send: null,
    buffer: Buffer.alloc(0),
    approvals: new Map(), // approvalId → {acpRequestId, options}
  };
  client.socket.send = (str) => { try { socket.write(encodeTextFrame(str)); } catch (_) {} };

  socket.on('data', (d) => {
    client.buffer = Buffer.concat([client.buffer, d]);
    const frames = decodeFrames(client.buffer);
    if (frames.length === 0) return;
    // 近似清空已消费字节（最小实现：整段消费）
    client.buffer = Buffer.alloc(0);
    for (const f of frames) {
      if (f.opcode === 0x8) { // close
        try { socket.end(Buffer.from([0x88, 0x00])); } catch (_) {}
        clients.delete(client);
        return;
      }
      if (f.opcode === 0x9) { try { socket.write(Buffer.from([0x8a, 0x00])); } catch (_) {} continue; } // ping→pong
      if (f.opcode !== 0x1) continue; // 只处理文本帧
      const msg = decryptFrame(f.payload.toString('utf8'));
      if (!msg || typeof msg !== 'object') continue;
      handleAppFrame(client, msg).catch((e) => log(`帧处理错误：${e.message}`));
    }
  });

  socket.on('error', () => { clients.delete(client); });
  socket.on('close', () => { clients.delete(client); });
});

async function handleAppFrame(client, msg) {
  // —— 鉴权（首帧必须 auth）——timingSafeEqual 需等长预判（#16 真 bug 教训）。
  const safeEqual = (a, b) =>
    a.length === b.length && crypto.timingSafeEqual(a, b);
  if (!client.authed) {
    if (msg.type === 'auth' && typeof msg.token === 'string' &&
        safeEqual(Buffer.from(msg.token), Buffer.from(TOKEN))) {
      client.authed = true;
      clients.add(client);
      sendTo(client, { type: 'auth_ok', fixedToken: true });
      log(`App 已鉴权（当前 ${clients.size} 台在线）`);
    } else {
      sendTo(client, { type: 'auth_denied' });
      log('鉴权失败（token 不匹配）');
      setTimeout(() => { try { client.socket.destroy(); } catch (_) {} }, 100);
    }
    return;
  }

  switch (msg.type) {
    case 'list': {
      const items = await acpListSessions();
      sendTo(client, { type: 'sessions', items });
      break;
    }
    case 'new': {
      // 新会话（session/new）——App「新会话」按钮的后端；响应里的
      // modes/configOptions 同帧下发（项 3：模型/思考/模式选择数据源）。
      try {
        await ensureInit();
        const r = await acp.request('session/new', { cwd: CWD, mcpServers: [] }, 60000);
        const sid = (r && (r.sessionId || r.id)) || '';
        if (!sid) throw new Error('session/new 未返回 sessionId');
        sendTo(client, { type: 'session_new', sessionId: sid });
        sendTo(client, sessionStatePayload(sid, r));
        log(`新会话：${sid}${r && r.configOptions ? `（configOptions ${r.configOptions.length} 项）` : ''}`);
      } catch (e) {
        sendTo(client, { type: 'error', code: 'session_new_failed', message: e.message });
      }
      break;
    }
    case 'open': {
      const sid = String(msg.sessionId || '');
      try {
        await ensureInit();
        // ACP session/load：重放历史经 session/update 通知（先于本响应到达）
        const r = await acp.request('session/load', { sessionId: sid, cwd: CWD, mcpServers: [] }, 60000);
        sendTo(client, sessionStatePayload(sid, r));
        // 收束帧——App 端据此停止「重放中」指示
        sendTo(client, { type: 'history_end', sessionId: sid });
        log(`会话已加载（重放完成）：${sid}`);
      } catch (e) {
        sendTo(client, { type: 'turn', sessionId: sid, kind: 'system', text: `（会话加载失败：${e.message}）` });
        sendTo(client, { type: 'history_end', sessionId: sid });
      }
      break;
    }
    case 'prompt': {
      const sid = String(msg.sessionId || '');
      const text = String(msg.text || '');
      const blocks = [{ type: 'text', text }, ...attachmentBlocks(msg.attachments)];
      if (!text && blocks.length <= 1) return;
      try {
        await ensureInit();
        // session/prompt 响应返回 stopReason；流式过程经 session/update 通知
        const result = await acp.request('session/prompt', {
          sessionId: sid,
          prompt: blocks,
        }, 30 * 60 * 1000); // 长回合：30 分钟上限（审批等待也含在内）
        sendTo(client, { type: 'turn_end', sessionId: sid, stopReason: result && result.stopReason });
      } catch (e) {
        sendTo(client, { type: 'turn', sessionId: sid, kind: 'system', text: `（发送失败：${e.message}）` });
        sendTo(client, { type: 'turn_end', sessionId: sid });
      }
      break;
    }
    case 'interrupt': {
      try { await acp.request('session/cancel', { sessionId: String(msg.sessionId || '') }, 10000); } catch (_) {}
      break;
    }
    case 'set_mode': {
      try {
        const r = await acp.request('session/set_mode', {
          sessionId: String(msg.sessionId || ''),
          modeId: String(msg.mode || ''),
        }, 10000);
        sendTo(client, sessionStatePayload(String(msg.sessionId || ''), r || {}));
      } catch (e) {
        sendTo(client, { type: 'error', code: 'set_mode_failed', message: e.message });
      }
      break;
    }
    case 'set_config': {
      // 项 3：session/set_config_option——category= model|model_config|
      // thought_level|mode 的标准选项（布尔选项需带 type:'boolean'）。
      const sid = String(msg.sessionId || '');
      try {
        await ensureInit();
        const params = { sessionId: sid, configId: String(msg.configId || '') };
        if (msg.boolean === true) params.value = msg.value === true ? true : false, params.type = 'boolean';
        else params.value = msg.value;
        const r = await acp.request('session/set_config_option', params, 20000);
        sendTo(client, sessionStatePayload(sid, r || {}));
        log(`set_config ${msg.configId} → ${JSON.stringify(msg.value).slice(0, 60)}`);
      } catch (e) {
        sendTo(client, { type: 'error', code: 'set_config_failed', message: e.message });
      }
      break;
    }
    case 'approval_answer': {
      const rec = client.approvals.get(String(msg.id || ''));
      if (!rec) { log(`approval_answer：未知审批 id=${msg.id}`); return; }
      client.approvals.delete(String(msg.id || ''));
      // ACP 应答：{outcome:{outcome, optionId?}}；outcome 词表按所选选项的
      // kind 映射（allow_once/allow_always/reject_once/reject_always），
      // 选项没给 kind 时按 id 语义推断。
      const opt = (rec.options || []).find((o) => o.optionId === msg.optionId) || {};
      let outcome = msg.optionId;
      if (opt.kind) outcome = opt.kind;
      else if (/allow|accept|yes/i.test(String(msg.optionId))) outcome = 'allow_once';
      else if (/deny|reject|decline|no/i.test(String(msg.optionId))) outcome = 'reject_once';
      acp.answer(rec.acpRequestId, { outcome: { outcome, optionId: msg.optionId } });
      // 收束所有在线端的审批横幅（应答方已本地收束）。
      broadcast({ type: 'approval_done', id: msg.id });
      log(`审批已应答：${msg.optionId} → ${outcome}`);
      break;
    }
    default:
      log(`未知帧类型：${msg.type}`);
  }
}

// —— ACP → App：流式更新 ——
acp.onUpdate = (params) => {
  const u = params.update || params;
  const sid = params.sessionId || u.sessionId || '';
  const kind = updateKind(u);
  if (kind) {
    const text = chunkText(u);
    if (text || kind === 'step') {
      broadcast({
        type: 'turn',
        sessionId: sid,
        kind,
        text: kind === 'step' ? (u.title || (u.toolCall && u.toolCall.title) || '工具调用') : text,
      });
      return;
    }
  }
  // 项 3：模式/配置/标题/用量的会话级更新 → 投影帧
  if (u.sessionUpdate === 'current_mode_update') {
    broadcast({ type: 'session_state', sessionId: sid, modes: { currentModeId: u.currentModeId ?? '', availableModes: [] } });
  } else if (u.sessionUpdate === 'config_option_update') {
    broadcast({ type: 'session_state', sessionId: sid, configOptions: Array.isArray(u.configOptions) ? u.configOptions : undefined });
  } else if (u.sessionUpdate === 'session_info_update') {
    const title = (u.sessionInfo && (u.sessionInfo.title ?? u.title)) ?? u.title;
    if (title) broadcast({ type: 'session_title', sessionId: sid, title: String(title) });
  } else if (u.sessionUpdate === 'usage_update') {
    const used = typeof u.used === 'number' ? u.used : null;
    const size = typeof u.size === 'number' ? u.size : null;
    if (used != null && size) {
      broadcast({ type: 'usage', tokensUsed: used, tokensSize: size });
    }
  }
};

// —— ACP → App：审批转发（绝不代答，10 分钟 ACP 侧自动取消）——
let approvalSeq = 0;
acp.onPermission = (acpRequestId, params) => {
  const sid = params.sessionId || '';
  const options = (params.options || []).map((o) => ({
    id: o.optionId,
    label: o.name || o.optionId,
    kind: o.kind,
  }));
  const id = `ap-${Date.now()}-${++approvalSeq}`;
  for (const c of clients) {
    c.approvals.set(id, { acpRequestId, options });
  }
  broadcast({
    type: 'approval',
    id,
    sessionId: sid,
    title: (params.toolCall && params.toolCall.title) || params.title || '请求批准一个操作',
    body: [params.toolCall && params.toolCall.kind, params.toolCall && params.toolCall.rawInput ? JSON.stringify(params.toolCall.rawInput).slice(0, 400) : null]
      .filter(Boolean).join(' · '),
    options,
  });
  log(`审批转发：${(params.toolCall && params.toolCall.title) || '操作'}（${options.length} 个选项）`);
};

// ---------- 额度轮询（agy usage --json，best-effort，5 分钟） ----------
function pollUsage() {
  execFile(AGY, ['usage', '--json'], { timeout: 15000 }, (err, stdout) => {
    if (err || !stdout) return; // 静默：额度是可选上报
    try {
      const j = JSON.parse(stdout);
      const pct = (x) => (typeof x === 'number' ? Math.round(x) : null);
      const five = pct(j.fiveHourPercent ?? j.fiveHourPct ?? (j.fiveHour && j.fiveHour.percent));
      const week = pct(j.weekPercent ?? j.weekPct ?? (j.week && j.week.percent));
      if (five !== null || week !== null) {
        broadcast({ type: 'usage', fiveHourPct: five ?? 0, weekPct: week ?? 0 });
      }
    } catch (_) { /* 形状不认识就不上报 */ }
  });
}
setInterval(pollUsage, 5 * 60 * 1000);

// ---------- 启动 ----------
server.listen(PORT, HOST, () => {
  log('守岸人 AG 连接器已启动（docs/phase0/14 §6 协议 / 复测 #15 项 6 / #17 演进）');
  log(`  WS 入口   ws://<本机IP>:${PORT}/agy   （监听 ${HOST}:${PORT}）`);
  log(`  token     ${TOKEN}   （固定 token，持久化于 ${CONFIG_FILE}；--rotate-token 可吊销）`);
  if (SECRET) log('  加密      AES-256-GCM 已启用（App 侧填同一个 secret）');
  else log('  加密      未启用（--secret <口令> 可开启 AES-256-GCM）');
  log(`  agy       ${AGY}（ACP stdio；会话 cwd=${CWD}）`);
  log('  App 侧    AG Shell → 连接器卡 → 填 URL + token（首次之后不用再输）');
  log('  提示      建议同网段（Tailscale/LAN）；公网请自行加穿透与加密');
});

process.on('SIGINT', () => { acp.dispose(); process.exit(0); });
process.on('SIGTERM', () => { acp.dispose(); process.exit(0); });
