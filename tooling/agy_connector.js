#!/usr/bin/env node
/**
 * 守岸人 PC 端薄连接器（复测 #15 项 6）—— 把 Antigravity CLI（`agy acp`）
 * 桥接到手机 App。docs/phase0/14 §6 线协议的单文件零依赖实现（Node ≥ 16，
 * 仅用内置模块：http / crypto / child_process / fs）。
 *
 * 职责边界（App 无法在 PC 上启动进程——这是唯一硬边界，见 doc 14 §7）：
 *   1. spawn `agy acp`（ACP v1，JSON-RPC 2.0 over stdin/stdout，换行分帧）
 *   2. 把 ACP 事件翻成 JSON 帧经 WebSocket 推给 App（Tailscale/LAN 直连）
 *   3. 审批请求转发（ACP session/request_permission → approval 帧 → 应答回注）
 *   4. 执行模式切换（session/set_mode）、打断（session/cancel）
 *   5. 额度上报（`agy usage --json` 轮询，best-effort）
 *
 * 线协议（与 App 侧 AgyConnectorClient 逐帧对齐；复测 #16 扩展）：
 *   ws://<host>:<port>/agy   首帧鉴权
 *   → {"type":"auth","token":"..."}          ← {"type":"auth_ok"} / auth_denied
 *   → {"type":"list"}                        ← {"type":"sessions","items":[...]}
 *   → {"type":"new"}                         ← {"type":"session_new","sessionId":"..."}
 *   → {"type":"open","sessionId":"..."}      ← session/load 重放为 turn 帧 + history_end
 *   → {"type":"prompt","sessionId":"...","text":"..."}
 *   → {"type":"interrupt","sessionId":"..."}
 *   → {"type":"set_mode","sessionId":"...","mode":"..."}      （可选）
 *   → {"type":"approval_answer","id":"...","optionId":"..."}
 *   ← {"type":"turn","sessionId":"...","kind":"user|text|thinking|step|system","text":"..."}
 *   ← {"type":"turn_end","sessionId":"...","stopReason"?}
 *   ← {"type":"history_end","sessionId":"..."}               （open 重放收束帧）
 *   ← {"type":"approval","id":"...","title":"...","body":"...","options":[{"id","label"}]}
 *   ← {"type":"approval_done","id":"..."}
 *   ← {"type":"usage","fiveHourPct":12,"weekPct":34}          （可选）
 *
 * 复测 #16 变更：
 *   - session/new 支持（App 侧「新会话」；旧版只能打开已有会话）；
 *   - session/load 重放现在原样转发 user_message_chunk（kind=user），
 *     App 端「点开历史会话看到内容」靠它；
 *   - open 完成后补发 history_end 收束帧（重放通知先于 load 响应到达）；
 *   - 会话列表两级兜底：主进程 session/list 失败/为空 → 短命 agy acp 进程
 *     （doc 14 §4：长命进程的 session/list 会过期，列表须短命进程刷新）→
 *     本地 ~/.gemini/antigravity-cli 目录扫描；
 *   - elicitation/create（表单问答）App 暂无渲染面 → 以 {action:'cancel'}
 *     回绝并记录（绝不编造答案）。
 *
 * 可选加密：--secret <口令> 后所有帧变为
 *   {"type":"enc","iv":"b64","tag":"b64","data":"b64"}
 *   （AES-256-GCM，密钥 = scrypt(secret, 'shorekeeper-agy', 32)；App 连接时
 *   填同一个 secret 即自动解密——AgyConnectorClient 已支持）
 *
 * 启动：
 *   node agy_connector.js                     # 0.0.0.0:9471，自动生成 token
 *   node agy_connector.js --port 9471 --host 0.0.0.0 --cwd D:\my-project
 *   node agy_connector.js --token 我自己的口令 --secret 我们的加密口令
 *   node agy_connector.js --agy "C:\Program Files\Antigravity\agy.exe"
 *
 * App 侧（AG Shell → 连接器卡）：
 *   URL   = ws://<PC 的 Tailscale IP>:9471/agy
 *   token = 启动时控制台打印的 token
 *   secret（可选）= 与 --secret 相同的口令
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
const TOKEN = args.token || crypto.randomBytes(18).toString('base64url');
const SECRET = typeof args.secret === 'string' && args.secret.length > 0 ? args.secret : null;

// ---------- 可选 AES-256-GCM ----------
let cipherKey = null;
if (SECRET) {
  // 密钥 = SHA-256("shorekeeper-agy:" + secret)——App 侧（Dart crypto）同式可导，
  // 避免引入 scrypt 参数耦合。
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
    // 复测 #16：elicitation/create（表单问答）App 暂无渲染面——以 cancel
    // 回绝（绝不编造答案），回合不至于悬挂。
    if (msg.method === 'elicitation/create') {
      log('elicitation/create（表单问答）→ App 暂不支持，已取消');
      this.answer(msg.id, { action: 'cancel' });
      return;
    }
    // 其余服务器→客户端请求/通知：记录（可扩展）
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

// session/update 的 update 变体 → turn 帧 kind
// 复测 #16：user_message_chunk（session/load 重放里用户自己的历史消息）
// 也转发——App 端「点开历史会话看到完整内容」靠它。
function updateKind(u) {
  switch (u.sessionUpdate) {
    case 'user_message_chunk': return 'user';
    case 'agent_message_chunk': return 'text';
    case 'agent_thought_chunk': return 'thinking';
    case 'tool_call': return 'step';
    case 'tool_call_update': return 'step';
    default: return null; // plan / file edits 等暂不投影（日志可见）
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

function normalizeSessions(r) {
  const list = Array.isArray(r) ? r : (r && r.sessions) || [];
  return list.map((s) => ({
    id: s.sessionId || s.id || '',
    title: s.title || s.displayName || s.sessionId || '未命名',
    updatedAt: s.updatedAt || s.updated_at || null,
  })).filter((s) => s.id);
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
          updatedAt: st.mtimeMs,
        });
      } catch (_) { /* 单条失败忽略 */ }
    }
  } catch (_) {
    log('本地会话目录也不可用（~/.gemini/antigravity-cli）——列表为空');
  }
  return out.slice(0, 50);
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
  // —— 鉴权（首帧必须 auth）——
  // 复测 #16：timingSafeEqual 要求等长——不等长直接抛异常 → auth_denied
  // 发不出去，App 侧只会「鉴权超时」（输错 token 的静默失败形态）。
  const safeEqual = (a, b) =>
    a.length === b.length && crypto.timingSafeEqual(a, b);
  if (!client.authed) {
    if (msg.type === 'auth' && typeof msg.token === 'string' &&
        safeEqual(Buffer.from(msg.token), Buffer.from(TOKEN))) {
      client.authed = true;
      clients.add(client);
      sendTo(client, { type: 'auth_ok' });
      log(`App 已鉴权（当前 ${clients.size} 台在线）`);
    } else {
      sendTo(client, { type: 'auth_denied' });
      log('鉴权失败（token 不匹配）');
      try { client.socket.socket ? null : null; } catch (_) {}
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
      // 复测 #16：新会话（session/new）——App「新会话」按钮的后端。
      try {
        await ensureInit();
        const r = await acp.request('session/new', { cwd: CWD, mcpServers: [] }, 60000);
        const sid = (r && (r.sessionId || r.id)) || '';
        if (!sid) throw new Error('session/new 未返回 sessionId');
        sendTo(client, { type: 'session_new', sessionId: sid });
        log(`新会话：${sid}`);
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
        await acp.request('session/load', { sessionId: sid, cwd: CWD, mcpServers: [] }, 60000);
        // 复测 #16：收束帧——App 端据此停止「重放中」指示；不再注入假文本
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
      if (!text) return;
      try {
        await ensureInit();
        // session/prompt 响应返回 stopReason；流式过程经 session/update 通知
        const result = await acp.request('session/prompt', {
          sessionId: sid,
          prompt: [{ type: 'text', text }],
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
        await acp.request('session/set_mode', {
          sessionId: String(msg.sessionId || ''),
          modeId: String(msg.mode || ''),
        }, 10000);
      } catch (e) { log(`set_mode 失败：${e.message}`); }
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
  if (!kind) return;
  const text = chunkText(u);
  if (!text && kind !== 'step') return;
  broadcast({
    type: 'turn',
    sessionId: sid,
    kind,
    text: kind === 'step' ? (u.title || u.toolCall?.title || '工具调用') : text,
  });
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
    title: params.toolCall?.title || params.title || '请求批准一个操作',
    body: [params.toolCall?.kind, params.toolCall?.rawInput ? JSON.stringify(params.toolCall.rawInput).slice(0, 400) : null]
      .filter(Boolean).join(' · '),
    options,
  });
  log(`审批转发：${params.toolCall?.title || '操作'}（${options.length} 个选项）`);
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
  log('守岸人 AG 连接器已启动（docs/phase0/14 §6 协议 / 复测 #15 项 6）');
  log(`  WS 入口   ws://<本机IP>:${PORT}/agy   （监听 ${HOST}:${PORT}）`);
  log(`  token     ${TOKEN}`);
  if (SECRET) log('  加密      AES-256-GCM 已启用（App 侧填同一个 secret）');
  else log('  加密      未启用（--secret <口令> 可开启 AES-256-GCM）');
  log(`  agy       ${AGY}（ACP stdio；会话 cwd=${CWD}）`);
  log('  App 侧    AG Shell → 连接器卡 → 填 URL + token → 连接');
  log('  提示      建议同网段（Tailscale/LAN）；公网请自行加穿透与加密');
});

process.on('SIGINT', () => { acp.dispose(); process.exit(0); });
process.on('SIGTERM', () => { acp.dispose(); process.exit(0); });
