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
 * ── 复测 #17 变更 ─────────────────────────────────────────────
 * A. 固定 token：token 首次启动生成后持久化到
 *    `%USERPROFILE%\.shorekeeper\agy-connector.json`，此后每次启动复用同一
 *    token——PC 重启后手机凭已存 token 直接重连，无需重输。
 *    `--rotate-token` 吊销重生成；`--token` 显式指定优先并落盘。
 * B. 模型/思考/模式选择：session/new 与 session/load 的响应里的
 *    `modes` 与 `configOptions` 原样转发为 `session_state` 帧；新增 `set_config` 帧。
 * C. 文件上传：prompt 帧可带 attachments[{name,mime,b64}]。
 * D. 会话列表：session/list 的 SessionInfo 形状逐键解析。
 * E. 多台手机在线时的 approval 应答按「收到该 approval 的同一台」回注。
 *
 * ── 复测 #18（本轮）变更 ─────────────────────────────────────────────
 * F. **authenticate（#18 根因）**：ACP 规范要求 initialize 后若
 *    `authMethods` 非空必须先 `authenticate` 再用会话方法——活体探针实证
 *    未认证时 session/new|list|authenticate 全部**无限挂起**（Antigravity
 *    ACP Server 1.6.7）。现 initialize → authenticate（首选 method，30s
 *    超时）→ 会话方法；失败/超时会话方法直接报精确错误，不再挂 30 分钟。
 * G. **发送即回显 + 等待态**：prompt 收到即广播 user turn（App 侧立现自己
 *    的消息——agy 活体回合不回 user_message_chunk）+ `turn_state`
 *    waiting→streaming→idle 帧驱动「正在回复」指示；本回合内抑制
 *    user_message_chunk 回声防重复。
 * H. **无输出看门狗**：prompt 后 90s 无任何 agent 帧 → 系统提示帧
 *    （已等待时长 + 最可能原因：后端网络不可达/等待审批/需要 agy login）；
 *    此后每 5 分钟再提示。回合本身不杀（可能仍在算）。
 * I. **WS 帧解析逐字节修正**：旧实现清整个 buffer，会把「完整帧 + 不完整
 *    帧尾」里的帧尾丢掉——大附件 prompt 帧跨多个 TCP 段时必损坏。现按
 *    消费字节数保留余量。
 * J. spawn 'error' 事件（ENOENT 等）接住 → pending 全部 reject（旧行为：
 *    spawn 失败后 pending 等到超时才报）。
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
 *   ← {"type":"turn_state","sessionId":"...","state":"waiting|streaming|idle","elapsedMs"?}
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
 *   node agy_connector.js                     # 0.0.0.0:9471，固定 token
 *   node agy_connector.js --port 9471 --host 0.0.0.0 --cwd D:\my-project
 *   node agy_connector.js --token 我的口令     # 显式指定（同样落盘）
 *   node agy_connector.js --rotate-token      # 吊销旧 token，重新生成
 *   node agy_connector.js --secret 我们的加密口令
 *   node agy_connector.js --agy "C:\Program Files\Antigravity\agy.exe"
 *
 * App 侧（AG Shell → 连接器卡）：URL = ws://<PC 的 Tailscale IP>:9471/agy，
 * token = 首次启动控制台打印（此后不变）；secret 可选与 --secret 相同。
 *
 * Windows 注意：`agy acp` 需要能访问 Google 后端（antigravity.google.com /
 * cloudcode-pa.googleapis.com）。#18 活体探针：无网络时 initialize 正常
 * （纯本地）但 authenticate/session/* 全部挂起——本连接器会以精确错误
 * 快速上报，不再让 App 端干等。审批超时：ACP 侧通常 10 分钟自动
 * cancelled——本连接器不代答、绝不静默放行。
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

// ---------- 固定 token：持久化 + 复用 ----------
const CONFIG_DIR = path.join(os.homedir(), '.shorekeeper');
const CONFIG_FILE = path.join(CONFIG_DIR, 'agy-connector.json');

function loadOrCreateToken() {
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
    this.pending = new Map();
    this.onUpdate = null;
    this.onPermission = null;
    this.onExit = null;
    this.authed = false;        // #18 F：authenticate 完成标记（换代即失效）
    this.authMethods = null;    // initialize 结果里的 authMethods 缓存
  }

  start() {
    if (this.proc) return;
    log(`spawn: ${AGY} acp (cwd=${CWD})`);
    // windowsHide: true 防止 Windows 弹出控制台黑窗
    this.proc = spawn(AGY, ['acp'], {
      cwd: CWD,
      stdio: ['pipe', 'pipe', 'pipe'],
      windowsHide: true,
    });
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
    // #18 J：spawn 本身失败（ENOENT / 权限）走 'error' 而不是 'exit'——
    // 旧实现只有 exit 处理，spawn 失败后 pending 会干等到超时。
    this.proc.on('error', (e) => {
      log(`agy acp spawn 失败：${e.message}`);
      this.proc = null;
      for (const [, p] of this.pending) {
        clearTimeout(p.timer);
        p.reject(new Error(`agy acp 无法启动：${e.message}`));
      }
      this.pending.clear();
      if (this.onExit) this.onExit();
    });
    this.proc.on('exit', (code, signal) => {
      log(`agy acp 退出（code=${code} signal=${signal}）——手机侧的 pending 请求将以错误结束`);
      this.proc = null;
      this.authed = false;
      this.authMethods = null;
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
    if (msg.method === 'elicitation/create') {
      log('elicitation/create（表单问答）→ App 暂不支持，已取消');
      this.answer(msg.id, { action: 'cancel' });
      return;
    }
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
function updateKind(u) {
  switch (u.sessionUpdate) {
    case 'user_message_chunk': return 'user';
    case 'agent_message_chunk': return 'text';
    case 'agent_thought_chunk': return 'thinking';
    case 'tool_call': return 'step';
    case 'tool_call_update': return 'step';
    default: return null;
  }
}

function chunkText(u) {
  const c = u.content || u.chunk || {};
  if (typeof c === 'string') return c;
  if (c && typeof c.text === 'string') return c.text;
  return '';
}

async function ensureInit() {
  const r = await acp.request('initialize', {
    protocolVersion: 1,
    clientCapabilities: { elicitation: { form: {} } },
  }, 20000);
  // 记住 Agent 声明的认证方法表（#18 F：authenticate 参数来源）
  if (r && Array.isArray(r.authMethods)) acp.authMethods = r.authMethods;
  await ensureAuthed();
}

// #18 F：ACP 规范——initialize 返回非空 authMethods 时，客户端必须先
// authenticate 才能用会话方法。活体实证（Antigravity ACP Server 1.6.7）：
// 未认证时 authenticate/session/new/session/list 全部**无限挂起**（后端
// 不可达时也一样挂）。这里 30s 快超时，失败抛精确错误；下次调用再重试
// （网络恢复后自愈）。
async function ensureAuthed() {
  if (acp.authed) return;
  const list = (acp.authMethods && acp.authMethods.length > 0)
    ? acp.authMethods
    : [{ id: 'oauth-personal' }];
  try {
    await acp.request('authenticate', { methodId: list[0].id }, 30000);
    acp.authed = true;
    log(`authenticate 成功（${list[0].id}）`);
  } catch (e) {
    acp.authed = false;
    const msg = `authenticate 失败：${e.message}（最可能：本机当前访问不了 ` +
      `Google 后端——检查代理/网络；或需在 PC 上先「agy login」）`;
    log(msg);
    throw new Error(msg);
  }
}

function updatedAtMs(v) {
  if (v == null) return null;
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  const s = String(v);
  const n = Number(s);
  if (s !== '' && Number.isFinite(n)) return n;
  const t = Date.parse(s);
  return Number.isNaN(t) ? null : t;
}

function normalizeSessions(r) {
  const list = Array.isArray(r) ? r : (r && (r.sessions || r.items)) || [];
  return list.map((s) => ({
    id: s.sessionId || s.id || '',
    title: s.title || s.displayName || s.sessionId || '未命名',
    cwd: s.cwd || '',
    updatedAt: updatedAtMs(s.updatedAt),
  })).filter((s) => s.id);
}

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

/** 短命 agy acp 进程拉列表 */
async function listViaShortLived() {
  const one = new AcpProcess();
  try {
    one.start();
    const r = await one.request('initialize', {
      protocolVersion: 1,
      clientCapabilities: { elicitation: { form: {} } },
    }, 20000);
    if (Array.isArray(r && r.authMethods)) one.authMethods = r.authMethods;
    // #18 F：短命进程同样必须 authenticate（未认证 session/list 挂起）
    one.authed = false;
    const list = (one.authMethods && one.authMethods.length > 0)
        ? one.authMethods : [{ id: 'oauth-personal' }];
    await one.request('authenticate', { methodId: list[0].id }, 30000);
    one.authed = true;
    const items = await one.request('session/list', {}, 20000);
    return normalizeSessions(items);
  } finally {
    one.dispose();
  }
}

// 主进程 session/list 返回空后，短命进程兜底加 10 秒节流，避免频繁 spawn
let lastShortLivedAt = 0;

async function acpListSessions() {
  try {
    await ensureInit();
    const r = await acp.request('session/list', {}, 15000);
    const items = normalizeSessions(r);
    if (items.length > 0) return items;
    log('session/list 返回空——尝试短命进程刷新');
  } catch (e) {
    log(`主进程 session/list 不可用（${e.message}）`);
    // #18：认证/后端不可达时短命进程也会以同样方式失败（都要 authenticate），
    // 直接退本地目录扫描，不再多烧一轮超时。
    if (String(e.message).includes('authenticate')) {
      log('（authenticate 失败——跳过短命进程，退本地目录扫描）');
      return scanLocalSessions();
    }
    log('——尝试短命进程');
  }
  // 节流：10 秒内不重复起短命进程
  const now = Date.now();
  if (now - lastShortLivedAt > 10000) {
    lastShortLivedAt = now;
    try {
      const items = await listViaShortLived();
      if (items.length > 0) {
        log(`短命进程 session/list 成功：${items.length} 条`);
        return items;
      }
    } catch (e) {
      log(`短命进程 session/list 也不可用（${e.message}）`);
    }
  }
  log('退回本地目录扫描');
  return scanLocalSessions();
}

function scanLocalSessions() {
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

// ---------- WebSocket 服务器 ----------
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

/** 解析客户端帧（含 mask 解包；返回 {frames, consumed}——consumed =
 *  完整帧占用的字节数，剩余是不完整帧尾必须保留，#18 I）。 */
function decodeFrames(buf) {
  const frames = [];
  let off = 0;
  while (off + 2 <= buf.length) {
    const b0 = buf[off], b1 = buf[off + 1];
    const opcode = b0 & 0x0f;
    const masked = (b1 & 0x80) !== 0;
    let len = b1 & 0x7f;
    let head = 2;
    if (len === 126) { if (off + 4 > buf.length) break; len = buf.readUInt16BE(off + 2); head = 4; }
    else if (len === 127) { if (off + 10 > buf.length) break; len = Number(buf.readBigUInt64BE(off + 2)); head = 10; }
    let mask = null;
    if (masked) { if (off + head + 4 > buf.length) break; mask = buf.slice(off + head, off + head + 4); }
    const total = head + (masked ? 4 : 0) + len;
    if (off + total > buf.length) break;
    let payload = buf.slice(off + head + (masked ? 4 : 0), off + total);
    off += total;
    if (masked && mask) {
      payload = Buffer.from(payload);
      for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i % 4];
    }
    frames.push({ opcode, payload });
  }
  return { frames, consumed: off };
}

const server = http.createServer((req, res) => {
  if (req.url === '/health') { res.writeHead(200); res.end('ok'); return; }
  res.writeHead(404); res.end();
});

const clients = new Set();

// #18 G：prompt 回声抑制——sessionId → 该会话是否有本连接器回显的回合
// 在途（true 期间，活体 user_message_chunk 一律丢弃防重复）。
const echoState = new Map();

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
    approvals: new Map(),
  };
  client.socket.send = (str) => { try { socket.write(encodeTextFrame(str)); } catch (_) {} };

  socket.on('data', (d) => {
    client.buffer = Buffer.concat([client.buffer, d]);
    // #18 I：只消费完整帧占用的字节——不完整帧尾保留等下一段
    //（旧实现清整个 buffer，大附件 prompt 帧跨 TCP 段时必丢帧）。
    const { frames, consumed } = decodeFrames(client.buffer);
    if (frames.length === 0) return;
    client.buffer = consumed >= client.buffer.length
        ? Buffer.alloc(0)
        : client.buffer.slice(consumed);
    for (const f of frames) {
      if (f.opcode === 0x8) {
        try { socket.end(Buffer.from([0x88, 0x00])); } catch (_) {}
        clients.delete(client);
        return;
      }
      if (f.opcode === 0x9) { try { socket.write(Buffer.from([0x8a, 0x00])); } catch (_) {} continue; }
      if (f.opcode !== 0x1) continue;
      const msg = decryptFrame(f.payload.toString('utf8'));
      if (!msg || typeof msg !== 'object') continue;
      handleAppFrame(client, msg).catch((e) => log(`帧处理错误：${e.message}`));
    }
  });

  socket.on('error', () => { clients.delete(client); });
  socket.on('close', () => { clients.delete(client); });
});

async function handleAppFrame(client, msg) {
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
        const r = await acp.request('session/load', { sessionId: sid, cwd: CWD, mcpServers: [] }, 60000);
        sendTo(client, sessionStatePayload(sid, r));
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
      // #18 G：发送即回显——agy 活体回合不回 user_message_chunk，App 侧
      // 「看不到自己发的消息、要切走再切回来」的直接根因。广播 user 帧
      // 让所有在线端立现；同回合内抑制真实 user_message_chunk 回声。
      const startedAt = Date.now();
      echoState.set(sid, true);
      sendTo(client, { type: 'turn', sessionId: sid, kind: 'user', text });
      broadcast({ type: 'turn_state', sessionId: sid, state: 'waiting' });
      // #18 H：无输出看门狗——90s 无任何 agent 帧给第一份诊断，此后每
      // 5 分钟再提示；回合不杀（审批等待/长任务都是合法长静默）。
      let watchdog = null;
      const armWatchdog = () => {
        watchdog = setTimeout(() => {
          const s = Math.round((Date.now() - startedAt) / 1000);
          broadcast({ type: 'turn', sessionId: sid, kind: 'system',
            text: `（已等待 ${s} 秒无回复——agent 无输出。常见原因：① 本机访问不了 ` +
              `Google 后端（检查代理/网络）② 正在等待工具审批（应有审批卡）③ ` +
              `agy 未登录。可点打断后重试）` });
          armWatchdog();
        }, 5 * 60 * 1000);
      };
      watchdog = setTimeout(() => {
        const s = Math.round((Date.now() - startedAt) / 1000);
        broadcast({ type: 'turn', sessionId: sid, kind: 'system',
          text: `（已等待 ${s} 秒无回复——若持续无响应，多为后端网络不可达或等待审批）` });
        armWatchdog();
      }, 90 * 1000);
      try {
        await ensureInit();
        const result = await acp.request('session/prompt', {
          sessionId: sid,
          prompt: blocks,
        }, 30 * 60 * 1000);
        clearTimeout(watchdog);
        echoState.set(sid, false);
        broadcast({ type: 'turn_state', sessionId: sid, state: 'idle' });
        const stop = result && result.stopReason;
        // stopReason 非 end_turn（refusal/error/cancelled 等）时如实透出，
        // 不再「静默 turn_end」让用户以为发丢了。
        if (stop && stop !== 'end_turn') {
          broadcast({ type: 'turn', sessionId: sid, kind: 'system',
            text: `（回合结束：${stop}——未产生完整回复）` });
        }
        sendTo(client, { type: 'turn_end', sessionId: sid, stopReason: stop });
      } catch (e) {
        clearTimeout(watchdog);
        echoState.set(sid, false);
        broadcast({ type: 'turn_state', sessionId: sid, state: 'idle' });
        broadcast({ type: 'turn', sessionId: sid, kind: 'system', text: `（发送失败：${e.message}）` });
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
      const opt = (rec.options || []).find((o) => o.optionId === msg.optionId) || {};
      let outcome = msg.optionId;
      if (opt.kind) outcome = opt.kind;
      else if (/allow|accept|yes/i.test(String(msg.optionId))) outcome = 'allow_once';
      else if (/deny|reject|decline|no/i.test(String(msg.optionId))) outcome = 'reject_once';
      acp.answer(rec.acpRequestId, { outcome: { outcome, optionId: msg.optionId } });
      broadcast({ type: 'approval_done', id: msg.id });
      log(`审批已应答：${msg.optionId} → ${outcome}`);
      break;
    }
    default:
      log(`未知帧类型：${msg.type}`);
  }
}

acp.onUpdate = (params) => {
  const u = params.update || params;
  const sid = params.sessionId || u.sessionId || '';
  const kind = updateKind(u);
  if (kind) {
    // #18 G：本连接器已回显的回合在途时，丢弃 agent 的 user_message_chunk
    // 回声（历史重放路径不受影响——重放不经 prompt）。
    if (kind === 'user' && echoState.get(sid) === true) return;
    const text = chunkText(u);
    if (text || kind === 'step') {
      if (kind !== 'user') {
        // 第一帧 agent 侧输出 → waiting 升级为 streaming（App 的「正在回复」
        // 指示转成流式呼吸光标）
        broadcast({ type: 'turn_state', sessionId: sid, state: 'streaming' });
      }
      broadcast({
        type: 'turn',
        sessionId: sid,
        kind,
        text: kind === 'step' ? (u.title || (u.toolCall && u.toolCall.title) || '工具调用') : text,
      });
      return;
    }
  }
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

function pollUsage() {
  // windowsHide: true 防止轮询时闪黑窗
  execFile(AGY, ['usage', '--json'], { timeout: 15000, windowsHide: true }, (err, stdout) => {
    if (err || !stdout) return;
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

server.listen(PORT, HOST, () => {
  log('守岸人 AG 连接器已启动');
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