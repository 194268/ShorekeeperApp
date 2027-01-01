/// Layer 4 —— Conversation V4（docs/phase0/08 ground truth，host bundle 提取）。
///
/// 传输承载：rpc-frame 逻辑字节 = JSON-RPC 信封 UTF-8（§3 Rue）：
/// ```
/// request      {id, method, params?}
/// notification {method, params?}
/// response     {id, result}
/// error        {id, error:{code:int, message, data?}}
/// ```
/// 事件通知方法 `v4/conversation/frame`，载荷 = wire 帧（complete/fragment，
/// wireVersion=3）→ 组装出 topic 帧 `{topic, subscriptionId, fromSeq, toSeq,
/// payload:{kind:"snapshot"|:"deltas",…}}`。
///
/// 版本纪律：hello/wire = 3；snapshot/sessions-index payload 内 = 1。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'crc32.dart';

/// V4 常量（§0/§5.2/§18）。
class V4Const {
  V4Const._();

  /// hello / wire 帧版本。
  static const wireVersion = 3;

  /// payload（snapshot 等）内版本。
  static const payloadVersion = 1;

  /// topic wire 帧分片上限（Ee.logicalFrameAssemblyMaxFragments，≠ rpc-frame 的 64）。
  static const topicMaxFragments = 1024;

  /// topic 逻辑帧上限 16MB。
  static const topicMaxBytes = 16 * 1024 * 1024;

  /// RPC 方法表（zt）与通知表（ds）——桌面**内部面**（网关→运行时），
  /// 移动端不可见。保留作文档锚点。
  static const mConversationSubscribe = 'v4/conversation/subscribe';
  static const mConversationResync = 'v4/conversation/resync';
  static const mConversationUnsubscribe = 'v4/conversation/unsubscribe';
  static const mConversationRowsRange = 'v4/conversation/rowsRange';
  static const mSessionsIndexReconcile = 'v4/sessionsIndex/reconcile';
  static const mCommand = 'v4/command';
  static const nConversationFrame = 'v4/conversation/frame';

  // ── 通道面方法（复测 #10：移动端真正入口，zcode-agent 通道）──
  static const cHello = 'helloConversationV4';
  static const cInitialize = 'initializeConversationV4';
  static const cSubscribeSessionsIndex = 'subscribeSessionsIndexV4';
  static const cUnsubscribeSessionsIndex = 'unsubscribeSessionsIndexV4';
  static const cResyncSessionsIndex = 'resyncSessionsIndexV4';
  static const cSubscribeConversation = 'subscribeConversationV4';
  static const cUnsubscribeConversation = 'unsubscribeConversationV4';
  static const cResyncConversation = 'resyncConversationV4';
  static const cSendCommand = 'sendConversationCommandV4';
  static const eConversationFrame = 'onDynamicConversationFrame';
  static const eSessionsIndexFrame = 'onDynamicSessionsIndexFrame';

  /// 闲时任务生命周期通知（ds.offPeakLifecycle → 终端面 onDynamicOffPeakLifecycle；
  /// 4.2.1 移动桥上闲时列表的唯一来源，复测 #11）。
  static const eOffPeakLifecycle = 'onDynamicOffPeakLifecycle';

  // ── 附件三段式（复测 #15 项 1b；§14：begin→chunk→commit→ref）──
  // 终端面真身 = zcode-agent 大对象上的 attachmentBeginV4/attachmentChunkV4/
  // attachmentCommitV4/attachmentAbortV4（bundle 4.2.1 实证：宿主方法从
  // 入参取 uploadId/sessionId/fileName/mime/...，connectionId 由宿主注入）。
  static const cAttachmentBegin = 'attachmentBeginV4';
  static const cAttachmentChunk = 'attachmentChunkV4';
  static const cAttachmentCommit = 'attachmentCommitV4';
  static const cAttachmentAbort = 'attachmentAbortV4';

  /// 工作区配置订阅（复测 #15 项 2：斜杠命令面板数据源）。
  static const cSubscribeWorkspaceConfig = 'subscribeWorkspaceConfigV4';
  static const cUnsubscribeWorkspaceConfig = 'unsubscribeWorkspaceConfigV4';
  static const eWorkspaceConfigFrame = 'onDynamicWorkspaceConfigFrame';
}

/// 附件常量（§14：Ee/WI 与 index.js 上传器 bN 同值）。
class V4Attachment {
  V4Attachment._();

  /// 单文件上限 20MB。
  static const maxBytes = 20 * 1024 * 1024;

  /// 原始 chunk 字节 384KB（base64 后 ≤512KB，服务端 attachmentChunkMaxBytes）。
  static const chunkBytes = 384 * 1024;

  /// 分片上限 64。
  static const maxChunks = 64;

  /// uploadId：`^[A-Za-z0-9][A-Za-z0-9._:-]*$`，1..128。
  static bool isValidUploadId(String id) =>
      id.length >= 1 &&
      id.length <= 128 &&
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]*$').hasMatch(id);

  /// totalChunks 对 totalBytes 的校验（superRefine：totalBytes===0 ⇔ 0 片）。
  static int chunksFor(int totalBytes) =>
      totalBytes == 0 ? 0 : (totalBytes + chunkBytes - 1) ~/ chunkBytes;
}

// ---------------- JSON-RPC 信封 ----------------

int _rpcId = 0;

/// 请求信封 {id, method, params}。
Map<String, dynamic> v4Request(String method, Map<String, dynamic> params) =>
    {'id': ++_rpcId, 'method': method, 'params': params};

/// 通知信封 {method, params}。
Map<String, dynamic> v4Notification(String method, Map<String, dynamic> params) =>
    {'method': method, 'params': params};

/// clientHello（通道面，复测 #10 重写）。
///
/// - **appVersion 是桌面 Conversation 协议能力版本（3.6.5）**——不是本 App
///   版本。社区实现的教训原文：「Sending 0.x here can disable V4 capabilities
///   such as sessions-index during server negotiation」；旧实现发 'unknown'。
/// - clientKind='mobileApp'（社区可用实现同款）。
/// - capabilities 对齐官方 web：workspaceHookReviewUi。
/// - **作为裸对象传参**（桌面网关 `kI.parse(K).strict()` 直接解析 clientHello；
///   旧实现包了一层 `{'clientHello': …}` → parse 失败）。
Map<String, dynamic> buildClientHello({
  required String clientId,
  String appVersion = '3.6.5',
  String clientKind = 'mobileApp',
}) =>
    {
      'kind': 'clientHello',
      'protocolVersion': V4Const.wireVersion,
      'clientId': clientId,
      'clientKind': clientKind,
      'appVersion': appVersion,
      'capabilities': {
        'workspaceHookReviewUi': true,
      },
    };

/// workspaceKey 现算（桌面 `Qe`/宿主 `zr`：`workspaceIdentity?.trim() || workspacePath`）。
///
/// 桌面 4.2.1 的 workspace 列表项里**没有** workspaceKey 字段——开桥必须带这个
/// 现算值，旧实现读不存在的键后回落到 path，带 identity 的工作区会开桥失败
/// （桌面报「目标工作区不在当前桌面窗口中」）。
String zcodeWorkspaceKey(Map<String, dynamic> workspace) {
  final identity = (workspace['workspaceIdentity']?.toString() ?? '').trim();
  if (identity.isNotEmpty) return identity;
  final path = (workspace['workspacePath']?.toString() ?? '').trim();
  if (path.isNotEmpty) return path;
  return (workspace['workspaceKey']?.toString() ?? '').trim();
}

/// workspace 订阅 scope（通道面）：identity?.trim() ?? path —— 桌面 bundle
/// `yj = resolveWorkspaceKey`：`t.workspaceIdentity?.trim() || t.workspacePath`。
/// workspaceKey 只用于 relay 控制层开桥，**永不进入 scope/topic**。
///
/// 复测 #12 修复：**remoteSessionId 必须贯穿**（复测 #10 原始结论，通道重写时
/// 丢失）——桌面运行时定位（`getExistingClient(w)`）按
/// workspaceIdentity+remoteSessionId 找存活运行时；远程工作区缺了它，
/// `existing-only` 订阅必然抛错、`start-if-needed` 也找不到目标运行时。
Map<String, dynamic> v4Scope(Map<String, dynamic> workspace) {
  final identity =
      (workspace['workspaceIdentity']?.toString() ?? '').trim();
  final path = workspace['workspacePath']?.toString() ?? '';
  final remote = (workspace['remoteSessionId']?.toString() ?? '').trim();
  return {
    if (identity.isNotEmpty) 'workspaceIdentity': identity,
    if (path.isNotEmpty) 'workspacePath': path,
    if (remote.isNotEmpty) 'remoteSessionId': remote,
  };
}

/// sessions-index 主题（bundle `rle`：`sessions-index/${identity?.trim()||path}`）。
String sessionsIndexTopic(Map<String, dynamic> scope) =>
    'sessions-index/${scope['workspaceIdentity'] ?? scope['workspacePath']}';

/// workspace 定位四元组（旧版兼容；workspaceKey 必填）。
Map<String, dynamic> v4Workspace({
  required String workspaceKey,
  String? workspacePath,
  String? workspaceIdentity,
  String? remoteSessionId,
}) =>
    {
      'workspaceKey': workspaceKey,
      if (workspacePath != null) 'workspacePath': workspacePath,
      if (workspaceIdentity != null) 'workspaceIdentity': workspaceIdentity,
      if (remoteSessionId != null) 'remoteSessionId': remoteSessionId,
    };

/// conversation/subscribe 参数（oSe + §4.2）。
Map<String, dynamic> buildConversationSubscribe({
  required String sessionId,
  required Map<String, dynamic> workspace,
  String connectionId = 'shorekeeper',
  String clientMode = 'web-remote-replayable',
  ({String logEpoch, int seq})? base,
  String visibility = 'foreground',
}) =>
    {
      'topic': 'conversation/$sessionId',
      'connectionId': connectionId,
      'clientMode': clientMode,
      'workspace': workspace,
      if (base != null)
        'base': {'logEpoch': base.logEpoch, 'seq': base.seq},
      'visibility': visibility,
    };

/// sessionsIndex 订阅参数（controller 版 wat；topic = sessions-index/<identity>）。
Map<String, dynamic> buildSessionsIndexSubscribe({
  required Map<String, dynamic> workspace,
  String connectionId = 'shorekeeper',
  String clientMode = 'web-remote-replayable',
}) =>
    {
      // 桌面端 bundle 锚点 subscribeSessionsIndexV4：Tc(zr(K)) =
      // sessions-index/<workspaceIdentity ?? workspacePath>（非 workspaceKey）
      'topic': 'sessions-index/${workspace['workspaceIdentity'] ?? workspace['workspacePath'] ?? workspace['workspaceKey']}',
      'connectionId': connectionId,
      'clientMode': clientMode,
      'workspace': workspace,
    };

/// resync 参数（pSe/vat）：游标回退或强制快照。
Map<String, dynamic> buildConversationResync({
  required String topic,
  required String subscriptionId,
  String connectionId = 'shorekeeper',
  ({String logEpoch, int seq})? base,
  bool forceSnapshot = true,
}) =>
    {
      'topic': topic,
      'subscriptionId': subscriptionId,
      'connectionId': connectionId,
      'base': base == null
          ? null
          : {'logEpoch': base.logEpoch, 'seq': base.seq},
      'forceSnapshot': forceSnapshot,
    };

/// rowsRange 参数（§4.4，limit ≤ 200）。
Map<String, dynamic> buildRowsRange({
  required Map<String, dynamic> workspace,
  required String sessionId,
  int? beforeRowId,
  int limit = 200,
}) =>
    {
      'workspace': workspace,
      'sessionId': sessionId,
      if (beforeRowId != null) 'beforeRowId': beforeRowId,
      'limit': limit,
    };

// ---------------- 命令（v4/command） ----------------

/// 命令 envelope（§9.1 Yct）：commandId 幂等、baseRevision 乐观锁、
/// inputOrigin="mobile"。
Map<String, dynamic> buildCommand({
  required String commandId,
  required String clientId,
  String? sessionId,
  int? baseRevision,
  required String type,
  required Map<String, dynamic> payload,
  Map<String, dynamic>? workspace,
}) =>
    {
      if (workspace != null) 'workspace': workspace,
      'inputOrigin': 'mobile',
      'commandId': commandId,
      'clientId': clientId,
      'sessionId': sessionId,
      if (baseRevision != null) 'baseRevision': baseRevision,
      'type': type,
      'payload': payload,
      'issuedAt': DateTime.now().millisecondsSinceEpoch,
    };

/// 常用命令 payload 构造器（全部按 §9.3 zc schema 字段名）。
class V4Commands {
  V4Commands._();

  static const createSession = 'createSession';
  static const sendText = 'sendText';
  static const stop = 'stop';
  static const resolveInteraction = 'resolveInteraction';
  static const switchModelConfig = 'switchModelConfig';
  static const sendQueuedNow = 'sendQueuedNow';
  static const editQueueItem = 'editQueueItem';
  static const deleteQueueItem = 'deleteQueueItem';
  static const reorderQueueItem = 'reorderQueueItem';
  static const setAutoDrain = 'setAutoDrain';
  static const cancelBackgroundWork = 'cancelBackgroundWork';
  static const renameSession = 'renameSession';

  // 复测 #0 功能补齐（§9.2 命令全集 + §9.3 payload schema，桌面 bundle 双份确认）：
  static const switchCollaborationMode = 'switchCollaborationMode';
  static const setFollowupMode = 'setFollowupMode';
  static const compact = 'compact';
  static const deleteSession = 'deleteSession';

  // #18 项 5（§9.3 zc schema）：编辑用户消息后重发 / 对某回合重新回复。
  // target = {rowId, entityId} strict；editUserQuery 的结果 disposition
  // ∈ rewind|fork|blocked（§9.4）。
  static const editUserQuery = 'editUserQuery';
  static const retryTurn = 'retryTurn';

  static Map<String, dynamic> editUserQueryPayload(
    int rowId,
    String entityId,
    String newText,
  ) =>
      {
        'target': {'rowId': rowId, 'entityId': entityId},
        'newText': newText,
        // 编辑重发的桌面语义 = 回退到该消息之前重发（#18 取桌面默认档；
        // preserve = 只替换文本不回退，不是「重新回复」语义）。
        'workspaceMode': 'rewind',
      };

  static Map<String, dynamic> retryTurnPayload(int rowId, String entityId) =>
      {
        'target': {'rowId': rowId, 'entityId': entityId},
      };

  static Map<String, dynamic> createSessionPayload({
    required String workspaceId,
    String? text,
    List<Map<String, dynamic>>? attachments,
  }) =>
      {
        'workspaceId': workspaceId,
        if (text != null)
          'firstInput': {
            'text': text,
            // firstInput.attachments（§9.3 zc.createSession：firstInput 内
            // 可选 attachments，cc 形状同 sendText）——新对话带附件一步完成。
            if (attachments != null && attachments.isNotEmpty)
              'attachments': attachments,
          },
      };

  static Map<String, dynamic> sendTextPayload(String text,
      {String delivery = 'startNow',
      List<Map<String, dynamic>>? attachments}) =>
      {
        'text': text,
        'requestedDelivery': delivery, // startNow | queue | guide
        // 附件引用（§14 cc：{ref,fileName,mime,bytes} strict；ref 来自
        // attachmentCommit）——复测 #15 项 1b。
        if (attachments != null && attachments.isNotEmpty)
          'attachments': attachments,
      };

  static const stopPayload = <String, dynamic>{};

  /// resolveInteraction：四字段互斥可选（§9.3/§20）。
  static Map<String, dynamic> resolveInteractionPayload(
          String interactionId,
          {String? optionId,
          String? freeText,
          String? action}) =>
      {
        'interactionId': interactionId,
        'answer': {
          if (optionId != null) 'optionId': optionId,
          if (freeText != null) 'freeText': freeText,
          if (action != null) 'action': action, // accept | decline | cancel
        },
      };

  /// switchModelConfig：三字段全部必填（§20 陷阱）。
  static Map<String, dynamic> switchModelConfigPayload({
    required String provider,
    required String model,
    required String thought,
  }) =>
      {'provider': provider, 'model': model, 'thought': thought};

  static Map<String, dynamic> renameSessionPayload(String title) =>
      {'title': title};

  /// switchCollaborationMode：mode ∈ build|edit|plan|yolo|guarded（§9.3）。
  static Map<String, dynamic> switchCollaborationModePayload(String mode) =>
      {'mode': mode};

  /// setFollowupMode：mode ∈ queue|guide。
  static Map<String, dynamic> setFollowupModePayload(String mode) =>
      {'mode': mode};

  /// sendText 携带引用上下文（conversationQuotes，xk：单条 text ≤8000、
  /// 总 text ≤16000）。添加上下文的可落地路径（复测 #0）。
  static List<Map<String, dynamic>> conversationQuotes(
          List<({String text, String? senderName, DateTime? sentAt})> quotes) => [
        for (final q in quotes)
          {
            'text': q.text,
            if (q.senderName != null) 'senderName': q.senderName,
            if (q.sentAt != null)
              'sentAt': q.sentAt!.toUtc().toIso8601String(),
          }
      ];

  /// sendText with quotes（引用其他消息作为上下文）。
  static Map<String, dynamic> sendTextPayloadWithQuotes(
          String text,
          List<({String text, String? senderName, DateTime? sentAt})>
              quotes) =>
      sendTextPayload(text)..['conversationQuotes'] = conversationQuotes(quotes);

  /// 附件引用（§14 cc strict：{ref,fileName,mime,bytes}，多余字段会被
  /// 桌面 zod strict 拒收）。
  static Map<String, dynamic> attachmentRef({
    required String ref,
    required String fileName,
    required String mime,
    required int bytes,
  }) =>
      {'ref': ref, 'fileName': fileName, 'mime': mime, 'bytes': bytes};

  /// attachmentBegin 入参（§14 Eat；scope+sessionId+uploadId+文件元数据；
  /// checksum 形如 `sha256:<64hex>`，可选——桌面零字节文件也要 0 片约定）。
  static Map<String, dynamic> attachmentBegin({
    required Map<String, dynamic> scope,
    required String sessionId,
    required String uploadId,
    required String fileName,
    required String mime,
    required int totalBytes,
    String? checksum,
  }) =>
      {
        ...scope,
        'sessionId': sessionId,
        'uploadId': uploadId,
        'fileName': fileName,
        'mime': mime,
        'totalBytes': totalBytes,
        'totalChunks': V4Attachment.chunksFor(totalBytes),
        if (checksum != null && checksum.isNotEmpty) 'checksum': checksum,
      };

  static Map<String, dynamic> attachmentChunk({
    required Map<String, dynamic> scope,
    required String sessionId,
    required String uploadId,
    required int chunkIndex,
    required String dataBase64,
  }) =>
      {
        ...scope,
        'sessionId': sessionId,
        'uploadId': uploadId,
        'chunkIndex': chunkIndex,
        'dataBase64': dataBase64,
      };

  static Map<String, dynamic> attachmentFinish({
    required Map<String, dynamic> scope,
    required String sessionId,
    required String uploadId,
  }) =>
      {...scope, 'sessionId': sessionId, 'uploadId': uploadId};

  /// workspace-config 订阅（§5.4 mJ：config{configOptions,slashCommands}——
  /// 斜杠命令面板数据源，复测 #15 项 2）。
  static Map<String, dynamic> buildWorkspaceConfigSubscribe({
    required Map<String, dynamic> workspace,
    String connectionId = 'shorekeeper',
    String clientMode = 'web-remote-replayable',
  }) =>
      {
        'topic': 'workspace-config/${workspace['workspaceIdentity'] ?? workspace['workspacePath'] ?? workspace['workspaceKey']}',
        'connectionId': connectionId,
        'clientMode': clientMode,
        'workspace': workspace,
      };
}

/// 命令 ack（§9.1 UM）：stale 非错误——带 revisionAtDecision 供 CAS 重试。
class V4CommandAck {
  V4CommandAck(this.raw)
      : commandId = raw['commandId']?.toString() ?? '',
        status = raw['status']?.toString() ?? '',
        message = raw['message']?.toString(),
        revisionAtDecision =
            raw['revisionAtDecision'] is num ? (raw['revisionAtDecision'] as num).toInt() : null;
  final Map<String, dynamic> raw;
  final String commandId;
  final String status; // accepted|rejected|stale|duplicate|noop|failed
  final String? message;
  final int? revisionAtDecision;
  bool get ok => status == 'accepted' || status == 'duplicate' || status == 'noop';
  bool get stale => status == 'stale';
}

/// CAS 命令发送器（§9.1 ub 语义）：stale ≤4 次，revisionAtDecision 回填。
class V4CasSender {
  V4CasSender({
    required this.send,
    this.maxAttempts = 4,
    this.currentRevision = 0,
  });

  /// 发送一条命令并等待 ack（由会话通道桥接）。
  final Future<V4CommandAck> Function(Map<String, dynamic> envelope) send;
  final int maxAttempts;
  int currentRevision;

  Future<V4CommandAck> run({
    required String commandId,
    required String clientId,
    String? sessionId,
    required String type,
    required Map<String, dynamic> payload,
    Map<String, dynamic>? workspace,
  }) async {
    var revision = currentRevision;
    V4CommandAck last = V4CommandAck({'status': 'failed', 'commandId': commandId});
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final envelope = buildCommand(
        commandId: commandId,
        clientId: clientId,
        sessionId: sessionId,
        baseRevision: revision,
        type: type,
        payload: payload,
        workspace: workspace,
      );
      final ack = await send(envelope);
      if (!ack.stale) {
        if (ack.ok && ack.revisionAtDecision != null) {
          currentRevision = ack.revisionAtDecision!;
        }
        return ack;
      }
      last = ack;
      revision = ack.revisionAtDecision ?? revision;
    }
    return last; // 连续 stale：把最后一次交调用方判断（消息含 revisionAtDecision）
  }
}

// ---------------- wire 帧（complete/fragment）组装 ----------------

/// topic wire 帧分片组装器（§5.2：logicalFrameId 聚片、crc32、16MB、1024 片）。
///
/// 宽松规则对齐社区可工作实现：`logicalFrameId`/`fragmentIndex`/`fragmentCount`/
/// `dataBase64` 必需；`logicalBytes`/`checksum` **出现才校验**（桌面 4.2.1 的
/// 事件 wire 帧不一定携带，旧实现缺一即丢帧 → 会话流无声中断）。
class TopicWireAssembler {
  TopicWireAssembler({this.maxBytes = V4Const.topicMaxBytes});
  final Map<String, _TopicAssembly> _staged = {};

  /// 单逻辑帧上限（默认 16MB）。
  final int maxBytes;

  /// 喂入 wire 帧载荷（onDynamic*Frame 事件参数）。
  /// complete 直接返回内层帧；fragment 收齐返回，否则 null。
  Map<String, dynamic>? ingest(Map<String, dynamic> wire) {
    final kind = wire['kind']?.toString();
    if (kind == 'complete') {
      final frame = wire['frame'];
      return frame is Map<String, dynamic> ? frame : null;
    }
    if (kind != 'fragment') return null;
    final id = wire['logicalFrameId']?.toString() ?? '';
    final idx = _intOf(wire['fragmentIndex']) ?? -1;
    final count = _intOf(wire['fragmentCount']) ?? -1;
    final logicalBytes = _intOf(wire['logicalBytes']);
    final dataB64 = wire['dataBase64']?.toString() ?? '';
    final checksum =
        (wire['checksum'] as Map<String, dynamic>?)?['value']?.toString() ?? '';
    if (id.isEmpty || count <= 0 || count > V4Const.topicMaxFragments) return null;
    if (idx < 0 || idx >= count) return null;
    if (logicalBytes != null &&
        (logicalBytes <= 0 || logicalBytes > maxBytes)) {
      return null;
    }

    final asm = _staged.putIfAbsent(
        id, () => _TopicAssembly(count, logicalBytes, checksum));
    if (asm.count != count || asm.logicalBytes != logicalBytes) {
      _staged.remove(id);
      return null;
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(dataB64);
    } catch (_) {
      _staged.remove(id);
      return null;
    }
    asm.parts[idx] = bytes;
    final total = asm.parts.values.fold<int>(0, (a, p) => a + p.length);
    if (total > maxBytes) {
      _staged.remove(id);
      return null;
    }
    if (asm.parts.length == count) {
      _staged.remove(id);
      if (logicalBytes != null && total != logicalBytes) return null;
      final full = Uint8List(total);
      var off = 0;
      for (var i = 0; i < count; i++) {
        final p = asm.parts[i]!;
        full.setRange(off, off + p.length, p);
        off += p.length;
      }
      if (checksum.isNotEmpty && crc32Hex(full) != checksum) return null;
      try {
        final j = jsonDecode(utf8.decode(full));
        return j is Map<String, dynamic> ? j : null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  int? _intOf(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
}

class _TopicAssembly {
  _TopicAssembly(this.count, this.logicalBytes, this.checksum);
  final int count;
  final int? logicalBytes;
  final String checksum;
  final Map<int, Uint8List> parts = {};
}

// ---------------- topic 帧与 snapshot/deltas 解析 ----------------

/// topic 帧投影（xM）。
class V4TopicFrame {
  V4TopicFrame(this.raw)
      : topic = raw['topic']?.toString() ?? '',
        subscriptionId = raw['subscriptionId']?.toString() ?? '',
        fromSeq = _intOf(raw['fromSeq']) ?? 0,
        toSeq = _intOf(raw['toSeq']) ?? 0;
  final Map<String, dynamic> raw;
  final String topic;
  final String subscriptionId;
  final int fromSeq;
  final int toSeq;

  bool get isSnapshot =>
      (raw['payload'] as Map<String, dynamic>?)?['kind'] == 'snapshot';
  bool get isDeltas =>
      (raw['payload'] as Map<String, dynamic>?)?['kind'] == 'deltas';

  /// snapshot 原始载荷（§6 pte）。
  Map<String, dynamic>? get snapshot =>
      (raw['payload'] as Map<String, dynamic>?)?['snapshot'] as Map<String, dynamic>?;

  /// deltas 列表（§7 uJ）。
  List<Map<String, dynamic>> get deltas {
    final p = raw['payload'] as Map<String, dynamic>?;
    final d = p?['deltas'];
    return d is List
        ? d.whereType<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];
  }

  static int? _intOf(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
}

/// 会话行 kind（§8 全集；未知 kind 容忍为 unreadable，绝不能丢帧）。
enum V4RowKind {
  turnHeader,
  userInput,
  assistantText,
  reasoning,
  toolCall,
  artifact,
  subagent,
  hookInvocation,
  timelineMarker,
  unreadable,
}

V4RowKind _rowKindOf(String? k) => switch (k) {
        'turnHeader' => V4RowKind.turnHeader,
        'userInput' => V4RowKind.userInput,
        'assistantText' => V4RowKind.assistantText,
        'reasoning' => V4RowKind.reasoning,
        'toolCall' => V4RowKind.toolCall,
        'artifact' => V4RowKind.artifact,
        'subagent' => V4RowKind.subagent,
        'hookInvocation' => V4RowKind.hookInvocation,
        'timelineMarker' => V4RowKind.timelineMarker,
        _ => V4RowKind.unreadable, // 前向兼容：未知 kind 不丢
      };

/// 会话行投影（基座 ft + 各 kind 关键字段；保留 raw）。
class V4Row {
  V4Row(this.raw)
      : rowId = _intOf(raw['rowId']) ?? 0,
        turnId = raw['turnId']?.toString() ?? '',
        entityId = raw['entityId']?.toString(),
        kind = _rowKindOf(raw['kind']?.toString()),
        sourceKind = raw['kind']?.toString() ?? '',
        text = raw['text']?.toString() ?? '',
        state = raw['state']?.toString() ?? raw['status']?.toString() ?? '',
        toolName = raw['toolName']?.toString(),
        toolCallId = raw['toolCallId']?.toString(),
        inputText = raw['inputText']?.toString(),
        outputText = _outputTextOf(raw['output']),
        summaryText = raw['summaryText']?.toString(),
        childSessionId = raw['childSessionId']?.toString(),
        canEdit = _actionFlag(raw, 'canEdit'),
        canRetry = _actionFlag(raw, 'canRetry'),
        canFork = _actionFlag(raw, 'canFork'),
        visible = raw['visibility'] == null || raw['visibility'] == 'visible';

  final Map<String, dynamic> raw;
  final int rowId;
  final String turnId;

  /// 行级操作定位键（#18 项 5：editUserQuery / retryTurn 的 target =
  /// {rowId, entityId} strict——entityId 由桌面在行上随发）。
  final String? entityId;

  /// 行级操作可用性（基座 ft.actions：canEdit / canRetry / canFork；
  /// 桌面未声明时为 null = 未知，UI 按「可尝试」处理，失败透传原因）。
  final bool? canEdit;
  final bool? canRetry;
  final bool? canFork;
  final V4RowKind kind;
  final String sourceKind;
  final String text;
  final String state; // assistantText: streaming|complete|interrupted|failed；toolCall: status
  final String? toolName;
  final String? toolCallId;
  final String? inputText;

  /// toolCall.output.text（d_：{text, display?, truncated?}）。
  final String? outputText;
  final String? summaryText;
  final String? childSessionId;
  final bool visible;

  static String? _outputTextOf(Object? o) {
    if (o is Map<String, dynamic>) {
      return o['text']?.toString();
    }
    return null;
  }

  static int? _intOf(Object? v) => v is int ? v : (v is num ? v.toInt() : null);

  /// actions.{flag}：true 为显式允许；缺字段/对象缺失 = null（未知）。
  static bool? _actionFlag(Map<String, dynamic> raw, String flag) {
    final a = raw['actions'];
    if (a is Map && a[flag] != null) return a[flag] == true;
    return null;
  }
}

/// snapshot 结构化投影（只取移动端渲染所需；raw 保留全量）。
class V4Snapshot {
  V4Snapshot(this.raw)
      : sessionId = raw['sessionId']?.toString() ?? '',
        logEpoch = raw['logEpoch']?.toString() ?? '',
        seq = _intOf(raw['seq']) ?? 0,
        revision = _intOf(raw['revision']) ?? 0,
        rowsWindow = [
          for (final r in (raw['rows'] as Map<String, dynamic>?)?['window'] as List? ?? [])
            if (r is Map<String, dynamic>) V4Row(r),
        ],
        totalRows = _intOf((raw['rows'] as Map<String, dynamic>?)?['totalCount']) ?? 0;
  final Map<String, dynamic> raw;
  final String sessionId;
  final String logEpoch;
  final int seq;
  final int revision;
  final List<V4Row> rowsWindow;
  final int totalRows;

  /// config：{provider, model, thought, thoughtLevels, ...}（§11）。
  Map<String, dynamic>? get config =>
      raw['config'] as Map<String, dynamic>?;

  /// usage.contextWindow.{usedTokens,maxTokens}（§12 油表）。
  ({int used, int max})? get contextUsage {
    final cw = (raw['usage'] as Map<String, dynamic>?)?['contextWindow'];
    if (cw is Map<String, dynamic>) {
      return (
        used: _intOf(cw['usedTokens']) ?? 0,
        max: _intOf(cw['maxTokens']) ?? 0,
      );
    }
    return null;
  }

  /// pendingInteractions（§13）原样列表（审批/提问投影在 app 适配器做）。
  List<Map<String, dynamic>> get pendingInteractions =>
      (raw['pendingInteractions'] as List?)
          ?.whereType<Map<String, dynamic>>()
          .toList() ??
      const [];

  /// backgroundWorks（后台任务面板）。
  List<Map<String, dynamic>> get backgroundWorks =>
      (raw['backgroundWorks'] as List?)
          ?.whereType<Map<String, dynamic>>()
          .toList() ??
      const [];

  /// subagents（子智能体只读入口）。
  Map<String, dynamic>? get subagents => raw['subagents'] as Map<String, dynamic>?;

  /// queue（消息队列）。
  Map<String, dynamic>? get queue => raw['queue'] as Map<String, dynamic>?;

  /// control（phase/canStop/stopState）。
  Map<String, dynamic>? get control => raw['control'] as Map<String, dynamic>?;

  static int? _intOf(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
}

/// delta op 枚举（§7 uJ 全集；未知 op 只记录不崩溃）。
enum V4DeltaOp {
  rowAppended,
  rowUpserted,
  rowRemoved,
  rowDelta,
  stateUpdated,
  pluginUiResourceUpdated,
  pluginUiResourceListChanged,
  pluginUiInstanceClosed,
  pluginUiAppToolCall,
  workflowRunUpdated,
  workflowRunRemoved,
  unknown,
}

V4DeltaOp _deltaOpOf(String? op) => switch (op) {
        'row.appended' => V4DeltaOp.rowAppended,
        'row.upserted' => V4DeltaOp.rowUpserted,
        'row.removed' => V4DeltaOp.rowRemoved,
        'row.delta' => V4DeltaOp.rowDelta,
        'state.updated' => V4DeltaOp.stateUpdated,
        'pluginUi.resourceUpdated' => V4DeltaOp.pluginUiResourceUpdated,
        'pluginUi.resourceListChanged' => V4DeltaOp.pluginUiResourceListChanged,
        'pluginUi.instanceClosed' => V4DeltaOp.pluginUiInstanceClosed,
        'pluginUi.appToolCall' => V4DeltaOp.pluginUiAppToolCall,
        'workflowRun.updated' => V4DeltaOp.workflowRunUpdated,
        'workflowRun.removed' => V4DeltaOp.workflowRunRemoved,
        _ => V4DeltaOp.unknown,
      };

/// delta 投影。
class V4Delta {
  V4Delta(this.raw)
      : op = _deltaOpOf(raw['op']?.toString()),
        row = raw['row'] is Map<String, dynamic> ? V4Row(raw['row'] as Map<String, dynamic>) : null,
        fromRowId = _intOf(raw['fromRowId']),
        deltaRowId = _intOf(raw['rowId']),
        path = raw['path']?.toString(),
        append = raw['append']?.toString();
  final Map<String, dynamic> raw;
  final V4DeltaOp op;
  final V4Row? row;
  final int? fromRowId;
  final int? deltaRowId;

  /// row.delta 的 path ∈ {text, inputText, output.text, summaryText}（KH）。
  final String? path;
  final String? append;

  /// state.updated patch。
  Map<String, dynamic>? get patch =>
      raw['patch'] as Map<String, dynamic>?;

  static int? _intOf(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
}

// ---------------- sessions-index（§5.3） ----------------

/// session 条目投影（PI）。
class V4SessionEntry {
  V4SessionEntry(this.raw)
      : sessionId = raw['sessionId']?.toString() ?? '',
        workspaceId = raw['workspaceId']?.toString() ?? '',
        title = raw['title']?.toString() ?? '',
        phase = raw['phase']?.toString() ?? '',
        lastOutcome = raw['lastOutcome']?.toString(),
        sessionEnded = raw['sessionEnded'] == true,
        hasBackgroundWork = raw['hasBackgroundWork'] == true,
        lastActivityAt = _ms(raw['lastActivityAt']),
        lastAssistantPreview = raw['lastAssistantPreview']?.toString(),
        parentSessionId = raw['parentSessionId']?.toString();

  final Map<String, dynamic> raw;
  final String sessionId;
  final String workspaceId;
  final String title;
  final String phase; // draft|prewarming|running|completedSuccess|completedInterrupted|error
  final String? lastOutcome;
  final bool sessionEnded;
  final bool hasBackgroundWork;
  final DateTime? lastActivityAt;
  final String? lastAssistantPreview;
  final String? parentSessionId;

  bool get running => phase == 'running' || phase == 'prewarming';
  bool get waitingApproval => raw['pendingInteraction'] != null;

  static DateTime? _ms(Object? v) =>
      v is num && v > 0 ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
}

/// sessions-index 帧投影（nle/ole）。
class V4SessionsIndexFrame {
  V4SessionsIndexFrame(this.raw);

  final Map<String, dynamic> raw;

  bool get isSnapshot =>
      (raw['payload'] as Map<String, dynamic>?)?['kind'] == 'snapshot';

  List<V4SessionEntry> get sessions {
    final p = raw['payload'] as Map<String, dynamic>?;
    final s = p?['snapshot'] is Map<String, dynamic>
        ? (p!['snapshot'] as Map<String, dynamic>)['sessions']
        : null;
    return s is List
        ? s.whereType<Map<String, dynamic>>().map(V4SessionEntry.new).toList()
        : <V4SessionEntry>[];
  }

  /// delta：session.upserted / session.removed。
  (String op, V4SessionEntry? upserted, String? removedId)? get delta {
    final p = raw['payload'] as Map<String, dynamic>?;
    final d = p?['deltas'];
    if (d is! List || d.isEmpty) return null;
    final first = d.whereType<Map<String, dynamic>>().firstOrNull;
    if (first == null) return null;
    final op = first['op']?.toString() ?? '';
    if (op == 'session.upserted' && first['session'] is Map<String, dynamic>) {
      return (op, V4SessionEntry(first['session'] as Map<String, dynamic>), null);
    }
    if (op == 'session.removed') {
      return (op, null, first['sessionId']?.toString());
    }
    return (op, null, null);
  }

  /// 复测 #10：**全部** delta（旧实现只取第一条——多变更帧丢数据）。
  List<V4SessionsIndexDelta> get deltas {
    final p = raw['payload'] as Map<String, dynamic>?;
    final d = p?['deltas'];
    if (d is! List) return const [];
    final out = <V4SessionsIndexDelta>[];
    for (final e in d.whereType<Map<String, dynamic>>()) {
      final op = e['op']?.toString() ?? '';
      if (op == 'session.upserted' && e['session'] is Map<String, dynamic>) {
        out.add(V4SessionsIndexDelta.upserted(
            V4SessionEntry(e['session'] as Map<String, dynamic>)));
      } else if (op == 'session.removed') {
        out.add(V4SessionsIndexDelta.removed(e['sessionId']?.toString() ?? ''));
      }
    }
    return out;
  }

  /// deltas 游标（fromSeq 应等于本地 seq，跳变 → resync）。
  ({int fromSeq, int toSeq})? get seqRange {
    final from = raw['fromSeq'];
    final to = raw['toSeq'];
    if (from is! num || to is! num) return null;
    return (fromSeq: from.toInt(), toSeq: to.toInt());
  }
}

/// 一条 sessions-index 增量。
class V4SessionsIndexDelta {
  const V4SessionsIndexDelta.upserted(this.upserted)
      : op = 'session.upserted',
        removedId = null;
  const V4SessionsIndexDelta.removed(this.removedId)
      : op = 'session.removed',
        upserted = null;

  final String op;
  final V4SessionEntry? upserted;
  final String? removedId;
}

extension _FirstOrNullX<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

// ---------------- pendingInteractions → 审批投影 ----------------

/// 交互种类（§13 oj）。
enum V4InteractionKind { permission, userInput, workspaceHookReview, pluginInstall, unknown }

class V4Interaction {
  V4Interaction(this.raw)
      : interactionId = raw['interactionId']?.toString() ?? '',
        kind = switch (raw['kind']?.toString()) {
          'permission' => V4InteractionKind.permission,
          'userInput' => V4InteractionKind.userInput,
          'workspaceHookReview' => V4InteractionKind.workspaceHookReview,
          'pluginInstall' => V4InteractionKind.pluginInstall,
          _ => V4InteractionKind.unknown,
        };

  final Map<String, dynamic> raw;
  final String interactionId;
  final V4InteractionKind kind;

  /// permission payload：{toolCallId, toolName, summary, options:[{optionId,label?,kind?}], fullAccessOption?}
  String? get toolName {
    final p = raw['payload'] as Map<String, dynamic>?;
    return p?['toolName']?.toString();
  }

  String? get summary {
    final p = raw['payload'] as Map<String, dynamic>?;
    return p?['summary']?.toString();
  }

  String? get prompt {
    final p = raw['payload'] as Map<String, dynamic>?;
    return p?['prompt']?.toString();
  }

  bool get freeText {
    final p = raw['payload'] as Map<String, dynamic>?;
    return p?['freeText'] == true;
  }

  /// options：permission 与 userInput 共用 {optionId, label?} 形状。
  List<({String optionId, String label})> get options {
    final p = raw['payload'] as Map<String, dynamic>?;
    final opts = p?['options'];
    final out = <({String optionId, String label})>[];
    if (opts is List) {
      for (final o in opts) {
        if (o is Map<String, dynamic>) {
          final id = o['optionId']?.toString() ?? '';
          if (id.isNotEmpty) {
            out.add((optionId: id, label: o['label']?.toString() ?? id));
          }
        }
      }
    }
    return out;
  }
}
