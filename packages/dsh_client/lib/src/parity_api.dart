/// DSH 对齐 API —— dsh-go 功能所需的全部端点（引擎 typert schema 源码级实证）。
///
/// 每个方法的参数键名/嵌套均逐条对照本机引擎 `@deepseek-ai/dsh-api-*/lib/typert.host.js`
/// （见 docs/phase0/13-dsh-endpoint-catalog.md）：`source:'json'` 的参数直传、名为
/// `request` 的对象参数包在 `request` 键下、`session/list` 例外用 `_request`。
/// 流式端点（mode:'stream'）走 mux，载荷统一为 `{args:{…}}`。
/// 全部返回原始 JSON 投影（Map/List），业务失败抛 [DshRpcException]。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'client.dart';
import 'rpc.dart';

extension DshParityApi on DshClient {
  Future<Map<String, dynamic>> _obj(String method, Map<String, Object?> args) async {
    final r = await rpc.call(method, args);
    if (!r.ok) {
      throw DshRpcException(r.message ?? '$method failed', code: r.code, details: r.error);
    }
    final v = r.value;
    return v is Map<String, dynamic> ? v : <String, dynamic>{'value': v};
  }

  Future<List<dynamic>> _list(String method, Map<String, Object?> args) async {
    final r = await rpc.call(method, args);
    if (!r.ok) {
      throw DshRpcException(r.message ?? '$method failed', code: r.code, details: r.error);
    }
    final v = r.value;
    return v is List ? v : const [];
  }

  Future<Object?> _raw(String method, Map<String, Object?> args) async {
    final r = await rpc.call(method, args);
    if (!r.ok) {
      throw DshRpcException(r.message ?? '$method failed', code: r.code, details: r.error);
    }
    return r.value;
  }

  Future<void> _void(String method, Map<String, Object?> args) async {
    await _raw(method, args);
  }

  /// 通用 Unary 调用（未单列的端点）；参数键名由调用方按 schema 负责。
  Future<Object?> callRaw(String method, Map<String, Object?> args) => _raw(method, args);

  /// 通用流打开（载荷自动包 `args`）。
  Stream<Object?> openStream(String method, Map<String, Object?> args) =>
      mux.open(method, {'args': args});

  static List<String> _strList(Object? v) =>
      v is List ? v.map((e) => e.toString()).toList() : const <String>[];

  /// account/* 端点要求的 `client` 身份对象。
  static Map<String, Object> accountClient({String locale = 'zh-CN', int timezoneOffsetSeconds = 28800}) => {
        'version': 'shorekeeper',
        'locale': locale,
        'timezoneOffsetSeconds': timezoneOffsetSeconds,
      };

  // ---------------------------------------------------------------- 会话

  /// `session/create`：request{workspaceId?|cwd?, sessionId?, agentPreset?} → {sessionId, agentPreset?}。
  Future<Map<String, dynamic>> createSession({
    String? cwd,
    String? workspaceId,
    String? sessionId,
    String? agentPreset,
  }) =>
      _obj('session/create', {
        'request': {
          if (workspaceId != null) 'workspaceId': workspaceId,
          if (cwd != null) 'cwd': cwd,
          if (sessionId != null) 'sessionId': sessionId,
          if (agentPreset != null) 'agentPreset': agentPreset,
        },
      });

  /// `session/rename`：request{sessionId, title} → {title, seq}。
  Future<Map<String, dynamic>> renameSessionRaw(String sessionId, String title) =>
      _obj('session/rename', {'request': {'sessionId': sessionId, 'title': title}});

  /// `session/search`：request{query} → {query, items:[{sessionId, snippet}], hasMore}（上限 20 条）。
  Future<Map<String, dynamic>> searchSessions(String query) =>
      _obj('session/search', {'request': {'query': query}});

  /// `session/selectModel`：request{sessionId, provider, model, reasoningEffort?} → {selected{…}}。
  Future<Map<String, dynamic>> selectModel(
    String sessionId, {
    required String provider,
    required String model,
    String? reasoningEffort,
  }) =>
      _obj('session/selectModel', {
        'request': {
          'sessionId': sessionId,
          'provider': provider,
          'model': model,
          if (reasoningEffort != null) 'reasoningEffort': reasoningEffort,
        },
      });

  /// `session/modelCatalog`（无参）：{default{provider,model,reasoningEffort?}, routableProviders[],
  /// groups[{id,name,models[{id,name,reasoning{efforts[],defaultEffort?}}]}], failures[]}。
  Future<Map<String, dynamic>> modelCatalogOf() => _obj('session/modelCatalog', {});

  /// `session/initializeDefaultModel`（无参）。
  Future<void> initializeDefaultModel() => _void('session/initializeDefaultModel', {});

  /// `session/updateQueue`：request{sessionId, itemId, action} → {accepted:true}。
  /// action = {kind:"edit", content:[{type:"text",text}]} | {kind:"remove"} | {kind:"steer"}。
  Future<void> updateQueue(
    String sessionId,
    String itemId, {
    List<Map<String, dynamic>>? editContent,
    bool remove = false,
    bool steer = false,
  }) async {
    final Map<String, dynamic> action;
    if (remove) {
      action = {'kind': 'remove'};
    } else if (steer) {
      action = {'kind': 'steer'};
    } else {
      action = {'kind': 'edit', 'content': editContent ?? []};
    }
    await _obj('session/updateQueue', {
      'request': {'sessionId': sessionId, 'itemId': itemId, 'action': action},
    });
  }

  /// `session/fork`：request{sessionId, atSeq?, allowMigration?} → {sessionId}。
  Future<String> forkSession(String sessionId, {int? atSeq, bool? allowMigration}) async {
    final v = await _obj('session/fork', {
      'request': {
        'sessionId': sessionId,
        if (atSeq != null) 'atSeq': atSeq,
        if (allowMigration != null) 'allowMigration': allowMigration,
      },
    });
    return v['sessionId']?.toString() ?? '';
  }

  /// `session/projections`：request{sessionId} → {asOfSeq, values{title?, inbox?, todos?, modelSelection?,
  /// userQuestions?, tokenUsage?, contextPressure?, sessionListMetadata?, …}} | {kind:"migration-required", values} | null。
  Future<Map<String, dynamic>?> projections(String sessionId) async {
    final r = await rpc.call('session/projections', {'request': {'sessionId': sessionId}});
    if (!r.ok) {
      throw DshRpcException(r.message ?? 'session/projections failed', code: r.code, details: r.error);
    }
    final v = r.value;
    return v is Map<String, dynamic> ? v : null;
  }

  /// `session/page` 原始事件（倒序游标分页）：request{address, throughSeq, beforeSeq?, maxMessages?, turnWindow?}
  /// → {records:[{type:"event", event{type,seq,time,data}}], hasMore}。
  Future<({List<Map<String, dynamic>> events, bool hasMore})> historyEvents(
    String sessionId, {
    required int throughSeq,
    int? beforeSeq,
    int maxMessages = 50,
  }) async {
    final v = await _obj('session/page', {
      'request': {
        'address': {'kind': 'session', 'sessionId': sessionId},
        'throughSeq': throughSeq,
        if (beforeSeq != null) 'beforeSeq': beforeSeq,
        'maxMessages': maxMessages,
      },
    });
    final recs = v['records'];
    final events = <Map<String, dynamic>>[
      if (recs is List)
        for (final r in recs)
          if (r is Map<String, dynamic> && r['event'] is Map<String, dynamic>)
            r['event'] as Map<String, dynamic>,
    ];
    return (events: events, hasMore: v['hasMore'] == true);
  }

  /// `session/prompt`（含附件）：content 块支持 text / image{mediaType,data,name} / file{receiptId}。
  Future<void> promptWithContent(
    String sessionId,
    List<Map<String, dynamic>> content, {
    bool steer = false,
    String? clientTimeZone,
  }) async {
    final r = await rpc.call('session/prompt', {
      'request': {
        'requestId': DateTime.now().microsecondsSinceEpoch.toString(),
        'sessionId': sessionId,
        'mode': steer ? 'steer' : 'queue',
        'content': content,
        if (clientTimeZone != null) 'clientTimeZone': clientTimeZone,
      },
    });
    if (!r.ok) {
      throw DshRpcException(r.message ?? 'session/prompt rejected', code: r.code, details: r.error);
    }
  }

  /// 图片附件块（内联 base64）。
  static Map<String, dynamic> imageBlock(Uint8List bytes, String mediaType, {String? name}) => {
        'type': 'image',
        'mediaType': mediaType,
        'data': base64Encode(bytes),
        if (name != null) 'name': name,
      };

  /// 文本块。
  static Map<String, dynamic> textBlock(String text) => {'type': 'text', 'text': text};

  /// 文件块：引用 [uploadFile] 返回的 receiptId。
  static Map<String, dynamic> fileBlock(String receiptId) => {'type': 'file', 'receiptId': receiptId};

  /// `sessionFeedback/record`：request{sessionId, text?, category?}。
  Future<void> recordSessionFeedback(String sessionId, String text, {String? category}) async {
    await _obj('sessionFeedback/record', {
      'request': {'sessionId': sessionId, 'text': text, if (category != null) 'category': category},
    });
  }

  // -------------------------------------------------------------- 工作区

  /// `workspace/pinSession` → {pinnedSessionIds}。
  Future<List<String>> pinSession(String sessionId) async {
    final v = await _obj('workspace/pinSession', {'request': {'sessionId': sessionId}});
    return _strList(v['pinnedSessionIds']);
  }

  /// `workspace/unpinSession` → {pinnedSessionIds}。
  Future<List<String>> unpinSession(String sessionId) async {
    final v = await _obj('workspace/unpinSession', {'request': {'sessionId': sessionId}});
    return _strList(v['pinnedSessionIds']);
  }

  /// `workspace/archiveSession`：request{sessionId, stopActivity?}（隐藏会话；dsh-go 的「删除会话」）。
  Future<void> archiveSession(String sessionId, {bool stopActivity = true}) async {
    await _obj('workspace/archiveSession', {
      'request': {'sessionId': sessionId, 'stopActivity': stopActivity},
    });
  }

  /// `workspace/unarchiveSession`。
  Future<void> unarchiveSession(String sessionId) async {
    await _obj('workspace/unarchiveSession', {'request': {'sessionId': sessionId}});
  }

  /// `workspace/follow` 流（无参）：baseline{value{items[{workspaceId,path,title,sessionIds,…}],
  /// archivedSessionIds[], pinnedSessionIds[]}} → replace / remove / upsert 增量帧。
  Stream<Object?> followWorkspace() => openStream('workspace/follow', {});

  /// `workspace/create`：request{path} → {workspace, created}。
  Future<Map<String, dynamic>> createWorkspace(String path) =>
      _obj('workspace/create', {'request': {'path': path}});

  /// `workspace/delete`：request{workspaceId} → {deleted}。
  Future<bool> deleteWorkspace(String workspaceId) async =>
      (await _obj('workspace/delete', {'request': {'workspaceId': workspaceId}}))['deleted'] == true;

  /// `workspace/rename`：request{workspaceId, title} → {workspace}。
  Future<Map<String, dynamic>> renameWorkspace(String workspaceId, String title) =>
      _obj('workspace/rename', {'request': {'workspaceId': workspaceId, 'title': title}});

  /// `workspace/insertBefore`：request{workspaceId, beforeWorkspaceId?} → {workspaceIds}。
  Future<List<String>> moveWorkspaceBefore(String workspaceId, {String? beforeWorkspaceId}) async {
    final v = await _obj('workspace/insertBefore', {
      'request': {
        'workspaceId': workspaceId,
        if (beforeWorkspaceId != null) 'beforeWorkspaceId': beforeWorkspaceId,
      },
    });
    return _strList(v['workspaceIds']);
  }

  /// `workspace/insertSessionBefore`：request{workspaceId, sessionId, beforeSessionId?} → {workspace}。
  Future<Map<String, dynamic>> moveSessionBefore(
    String workspaceId,
    String sessionId, {
    String? beforeSessionId,
  }) =>
      _obj('workspace/insertSessionBefore', {
        'request': {
          'workspaceId': workspaceId,
          'sessionId': sessionId,
          if (beforeSessionId != null) 'beforeSessionId': beforeSessionId,
        },
      });

  /// `workspace/initializeDefault`（无参）。
  Future<void> initializeDefaultWorkspace() => _void('workspace/initializeDefault', {});

  // ---------------------------------------------------------- 工作区文件

  /// `workspaceFiles/list`：path → {path, entries[{name, path, type, …}]}。
  Future<Map<String, dynamic>> listWorkspaceFiles(String path) =>
      _obj('workspaceFiles/list', {'path': path});

  /// `workspaceFiles/read`：path, range{offset, limit} → {offset, text, …}。
  Future<Map<String, dynamic>> readWorkspaceFile(String path, {int offset = 1, int limit = 400}) =>
      _obj('workspaceFiles/read', {
        'path': path,
        'range': {'offset': offset, 'limit': limit},
      });

  /// `workspaceFiles/readBytes`：path, options{range{offset?, length?}?, baseFile?}。
  Future<Object?> readWorkspaceBytes(String path, {int? offset, int? length}) => _raw(
        'workspaceFiles/readBytes',
        {
          'path': path,
          'options': {
            if (offset != null || length != null)
              'range': {if (offset != null) 'offset': offset, if (length != null) 'length': length},
          },
        },
      );

  /// `workspaceFiles/stat`：path → {absolutePath, version, bytes}。
  Future<Map<String, dynamic>> statWorkspaceFile(String path) =>
      _obj('workspaceFiles/stat', {'path': path});

  /// `workspaceFiles/changes` 流：path → 文件/目录变更帧。
  Stream<Object?> watchWorkspaceFile(String path) =>
      openStream('workspaceFiles/changes', {'path': path});

  // ------------------------------------------------------------ 目录选择

  /// `directoryPicker/list`：path → {path, home, crumbs[], entries[{name, path, hidden}], truncated}。
  Future<Map<String, dynamic>> listDirectory(String path) =>
      _obj('directoryPicker/list', {'path': path});

  /// `directoryPicker/createDirectory`：path, name → 新目录 path。
  Future<String> createDirectory(String path, String name) async =>
      (await _raw('directoryPicker/createDirectory', {'path': path, 'name': name}))?.toString() ?? '';

  /// `directoryPicker/pick`（无参，宿主桌面弹系统选择器）→ path | null。
  Future<String?> pickDirectory() async => (await _raw('directoryPicker/pick', {}))?.toString();

  // ------------------------------------------------------------ 上传/引用

  /// 上传文件 → `{receiptId, file{attachmentId, name, bytes}}`；
  /// receiptId 用于 session/prompt 的 `{type:"file", receiptId}` 块，
  /// **只在接收 Agent（= [sessionId]）作用域内可引用**（engine typert desc）。
  ///
  /// 双路由（引擎 `client.js` `upload()` 同款；doc 13 前轮「引擎无移动端文件面」
  /// 结论作废——文件面一直在，断点是参数没接对）：
  /// ① 二进制 `POST /api/session/uploadFileBinary?sessionId=…&name=…`
  ///    （octet-stream，传输超时放宽 10 分钟，无 base64 膨胀）；
  /// ② 回退内联 `fileUploads/upload` —— args **必带 `agentId`**：
  ///    typert `scope{context:'agent', wire:'agentId'}`，首参 agent 走
  ///    `source:'lookup'`（不进 JSON schema），网关 `assertExactArguments`
  ///    把它计入 expected 且不在 acceptsMissing —— 缺失即
  ///    `gateway/arguments-invalid: missing "agentId"`（与 commands/execute
  ///    第七轮实证同款；官方客户端也是 `fileUploads.upload(sessionId, {data})`）。
  Future<Map<String, dynamic>> uploadFile(Uint8List bytes,
      {required String sessionId, String? name}) async {
    final q = StringBuffer('?sessionId=')
      ..write(Uri.encodeQueryComponent(sessionId));
    if (name != null && name.isNotEmpty) {
      q.write('&name=${Uri.encodeQueryComponent(name)}');
    }
    final (status, j) =
        await rpc.postRaw('/api/session/uploadFileBinary$q', bytes);
    if (status == 200 && j != null) {
      if (j['ok'] == true) {
        final v = j['value'];
        if (v is Map<String, dynamic>) return v;
        throw DshRpcException('upload route returned invalid receipt',
            code: 'transport');
      }
      // 二进制路由权威应答的业务错误（如超大/无权限）——不再回退重试。
      final err = j['error'];
      final em = err is Map<String, dynamic> ? err : const <String, dynamic>{};
      throw DshRpcException(
        em['message']?.toString() ?? 'upload rejected',
        code: em['code']?.toString(),
        details: err,
      );
    }
    // 非 200（老引擎未挂载该路由 404 等）→ 内联回退。
    final r = await rpc.call('fileUploads/upload', {
      'agentId': sessionId,
      'request': {'data': base64Encode(bytes), if (name != null) 'name': name},
    });
    if (!r.ok) {
      throw DshRpcException(r.message ?? 'fileUploads/upload rejected',
          code: r.code, details: r.error);
    }
    return (r.value as Map<String, dynamic>);
  }

  /// `fileReferences/list`：query → [{path, kind:"file"|"directory"}]（@ 文件引用补全）。
  Future<List<dynamic>> fileReferences(String query) =>
      _list('fileReferences/list', {'query': query});

  /// `sessionReferenceResolver/candidates`：query → [{mention, sessionId, label, displayTitle, cwd, sameWorkspace, createdAt}]。
  Future<List<dynamic>> sessionReferenceCandidates(String query) =>
      _list('sessionReferenceResolver/candidates', {'query': query});

  /// `session/attachment`：request{sessionId, attachmentId} → {attachment{…}}（读取会话内图片）。
  Future<Map<String, dynamic>> sessionAttachment(String sessionId, String attachmentId) => _obj(
        'session/attachment',
        {'request': {'sessionId': sessionId, 'attachmentId': attachmentId}},
      );

  /// `session/workspacePathApplications`：request{path} → [{id, name, default, icon}]。
  Future<List<dynamic>> workspacePathApplications(String path) =>
      _list('session/workspacePathApplications', {'request': {'path': path}});

  /// `session/canOpenWorkspacePath`（无参）→ bool。
  Future<bool> canOpenWorkspacePath() async => (await _raw('session/canOpenWorkspacePath', {})) == true;

  /// `session/openWorkspacePath`：request{path, action?, application?} → {opened}。
  Future<bool> openWorkspacePath(String path, {String? action, String? application}) async =>
      (await _obj('session/openWorkspacePath', {
        'request': {
          'path': path,
          if (action != null) 'action': action,
          if (application != null) 'application': application,
        },
      }))['opened'] == true;

  // ------------------------------------------------------- 命令/技能/预设

  /// `commands/list` → [{name, description, …}]。
  Future<List<dynamic>> commandsList() => _list('commands/list', {});

  /// `commands/execute`：line, submittedAttachments → 输出文本（不发给模型）。
  ///
  /// 复测 #12 活体实证：本机引擎 4.2.x 网关校验 **`agentId` 必填**
  /// （缺失报 `gateway/arguments-invalid: missing "agentId"`）——旧实现只发
  /// line+submittedAttachments，权限预设/斜杠命令全部被网关拒绝。
  Future<String> commandsExecute(String line,
      {required String agentId, List<Object?> attachments = const []}) async {
    final v = await _raw('commands/execute',
        {'agentId': agentId, 'line': line, 'submittedAttachments': attachments});
    return v?.toString() ?? '';
  }

  /// `skills/list`：request{sessionId} → {skills[{name, description, whenToUse?, path?, modelInvocable}]}。
  Future<Map<String, dynamic>> skillsList(String sessionId) =>
      _obj('skills/list', {'request': {'sessionId': sessionId}});

  /// `agentPresets/list` → {presets[{id, name?, description?, isDefault, broken?}]}。
  Future<Map<String, dynamic>> agentPresetsList() => _obj('agentPresets/list', {});

  /// `agentPresets/read`：agentPreset → {agentPreset, content(YAML), name, description}。
  Future<Map<String, dynamic>> agentPresetRead(String agentPreset) =>
      _obj('agentPresets/read', {'agentPreset': agentPreset});

  /// `agentPresets/select`：agentPreset → preset id。
  Future<String> agentPresetSelect(String agentPreset) async =>
      (await _raw('agentPresets/select', {'agentPreset': agentPreset}))?.toString() ?? '';

  /// `permissionPresets/catalog` → {options[{value, name, description?}], defaultOptions[], defaultPreset}。
  Future<Map<String, dynamic>> permissionPresetsCatalog() =>
      _obj('permissionPresets/catalog', {});

  // ---------------------------------------------------------------- 问答

  /// `userQuestions/answer`：callId, answer{answers:[{id, selected:[选项 label], custom?}]}
  /// → true。批次内每个问题必须恰好答一次。
  Future<bool> answerUserQuestions(String callId, List<Map<String, dynamic>> answers) async =>
      (await _raw('userQuestions/answer', {
        'callId': callId,
        'answer': {'answers': answers},
      })) ==
      true;

  /// `userQuestions/attachWait` 流：callId → {remainingMs}（持有计时等待；关流即释放）。
  Stream<Object?> attachQuestionWait(String callId) =>
      openStream('userQuestions/attachWait', {'callId': callId});

  // ------------------------------------------------------------ 后台任务

  /// `job/list` 流：request{sessionId} → {type:"rows", jobs[{id, kind, label, status, progress, detail,
  /// startedAt, finishedAt, output{total, earliest, spillPaths?}, owner?}]}（全量帧，开流即一帧）。
  Stream<Object?> followJobs(String sessionId) =>
      openStream('job/list', {'request': {'sessionId': sessionId}});

  /// `job/kill`：request{sessionId, jobId}。
  Future<void> killJob(String sessionId, String jobId) async {
    await _obj('job/kill', {'request': {'sessionId': sessionId, 'jobId': jobId}});
  }

  /// `job/follow` 流：request{jobId, sessionId?, from?}（绝对字节偏移续读）→ 任务输出与终态。
  Stream<Object?> followJob(String jobId, {String? sessionId, int? from}) => openStream('job/follow', {
        'request': {
          'jobId': jobId,
          if (sessionId != null) 'sessionId': sessionId,
          if (from != null) 'from': from,
        },
      });

  // ---------------------------------------------------------------- 终端

  /// `terminal/create`：request{id, cols, rows, shellPath?} → {id, title, shell, cwd, cols, rows, state, exitCode, error}。
  Future<Map<String, dynamic>> terminalCreate(String id, {int cols = 80, int rows = 24, String? shellPath}) =>
      _obj('terminal/create', {
        'request': {'id': id, 'cols': cols, 'rows': rows, if (shellPath != null) 'shellPath': shellPath},
      });

  /// `terminal/attach` 流：id → {snapshot{sequence, screen, info}} + 后续输出帧（输入帧按同流回写）。
  Stream<Object?> terminalAttach(String id) => openStream('terminal/attach', {'id': id});

  /// `terminal/list`：sessionId → [{id, title, shell, cwd, cols, rows, state, exitCode}]。
  Future<List<dynamic>> terminalList(String sessionId) =>
      _list('terminal/list', {'sessionId': sessionId});

  /// `terminal/close`：id。
  Future<void> terminalClose(String id) => _void('terminal/close', {'id': id});

  /// `terminal/shells`（无参）→ [{path, args[], name}]。
  Future<List<dynamic>> terminalShells() => _list('terminal/shells', {});

  /// `terminal/environment`（无参）→ {cwd, maxInputBytes, maxBufferedBytes, maxCols, maxRows, scrollback}。
  Future<Map<String, dynamic>> terminalEnvironment() => _obj('terminal/environment', {});

  /// `terminal/rename`：id, title。
  Future<void> terminalRename(String id, String title) =>
      _void('terminal/rename', {'id': id, 'title': title});

  /// `terminal/retain`：sessionId, id → {type}。
  Future<Map<String, dynamic>> terminalRetain(String sessionId, String id) =>
      _obj('terminal/retain', {'sessionId': sessionId, 'id': id});

  // ---------------------------------------------------------------- 插件

  /// `pluginManager/listPlugins` → 当前插件行。
  Future<Object?> pluginManagerListPlugins() => _raw('pluginManager/listPlugins', {});

  /// `pluginManager/listBundles` → 已装 / 官方目录 bundle。
  Future<Object?> pluginManagerListBundles() => _raw('pluginManager/listBundles', {});

  /// `pluginManager/setPluginEnabled`：id, enabled。
  Future<void> setPluginEnabled(String id, bool enabled) =>
      _void('pluginManager/setPluginEnabled', {'id': id, 'enabled': enabled});

  /// `pluginManager/setBundleEnabled`：name, enabled。
  Future<void> setBundleEnabled(String name, bool enabled) =>
      _void('pluginManager/setBundleEnabled', {'name': name, 'enabled': enabled});

  /// `pluginManager/installBundle`：spec, options{enabled?, saveExact?, requestId?, approvedBuilds?, registry?}。
  Future<void> installBundle(String spec, {bool? enabled, String? requestId, String? registry}) =>
      _void('pluginManager/installBundle', {
        'spec': spec,
        'options': {
          if (enabled != null) 'enabled': enabled,
          if (requestId != null) 'requestId': requestId,
          if (registry != null) 'registry': registry,
        },
      });

  /// `pluginManager/removeBundle`：name。
  Future<void> removeBundle(String name) => _void('pluginManager/removeBundle', {'name': name});

  /// `pluginManager/cancelInstall`：requestId → {status}。
  Future<Map<String, dynamic>> cancelInstall(String requestId) =>
      _obj('pluginManager/cancelInstall', {'requestId': requestId});

  /// `pluginManager/inspect`：spec, options{registry?}。
  Future<Object?> inspectPlugin(String spec, {String? registry}) => _raw('pluginManager/inspect', {
        'spec': spec,
        'options': {if (registry != null) 'registry': registry},
      });

  /// `pluginManager/waitForInstall`：requestId → 安装结果。
  Future<String> waitForInstall(String requestId) async =>
      (await _raw('pluginManager/waitForInstall', {'requestId': requestId}))?.toString() ?? '';

  /// `pluginManager/registries` → {registry, fallbackRegistries[], resolved}。
  Future<Map<String, dynamic>> pluginRegistries() => _obj('pluginManager/registries', {});

  /// `pluginMarket/search`：url, query{text, …} → 一页市场结果。
  Future<Object?> pluginMarketSearch({String url = '', String text = ''}) => _raw('pluginMarket/search', {
        'url': url,
        'query': {'text': text},
      });

  /// `pluginMarket/listIndexes`（无参）。
  Future<Object?> pluginMarketIndexes() => _raw('pluginMarket/listIndexes', {});

  /// `pluginMarket/setIndexes`：urls[]。
  Future<void> setPluginMarketIndexes(List<String> urls) =>
      _void('pluginMarket/setIndexes', {'urls': urls});

  /// `pluginInventory/list` → 插件清单。
  Future<Object?> pluginInventoryList() => _raw('pluginInventory/list', {});

  // ---------------------------------------------------------------- 语音

  /// `speech/catalog` → {maxAudioBytes, maxDurationSeconds, providers[{id, name, location, languages, preparation, …}]}。
  Future<Map<String, dynamic>> speechCatalog() => _obj('speech/catalog', {});

  /// `speech/follow` 流（无参）→ 提供商就绪度（含 preparation 状态机）。
  Stream<Object?> followSpeech() => openStream('speech/follow', {});

  /// `speech/prepare`：providerId, options{downloadSource?}（准备识别器，可能下载模型）。
  Future<void> speechPrepare(String providerId, {String? downloadSource}) =>
      _void('speech/prepare', {
        'providerId': providerId,
        'options': {if (downloadSource != null) 'downloadSource': downloadSource},
      });

  /// `speech/cancelPreparation`：providerId。
  Future<void> speechCancelPreparation(String providerId) =>
      _void('speech/cancelPreparation', {'providerId': providerId});

  /// `speech/configure`：patch{providerId?, language?}（持久化识别偏好）。
  Future<void> speechConfigure({String? providerId, String? language}) => _void('speech/configure', {
        'patch': {if (providerId != null) 'providerId': providerId, if (language != null) 'language': language},
      });

  /// `speech/transcribe`：request{audioBase64(规范 WAV), providerId?, language?}
  /// → {text, audioSeconds, inferenceSeconds}。
  Future<Map<String, dynamic>> speechTranscribe(Uint8List wav, {String? providerId, String? language}) =>
      _obj('speech/transcribe', {
        'request': {
          'audioBase64': base64Encode(wav),
          if (providerId != null) 'providerId': providerId,
          if (language != null) 'language': language,
        },
      });

  /// 一步到位的听写编排（复测 #17 项 1，SkVoice 后备路径）：
  /// catalog → selection 指定的 provider → 未就绪时 prepare 并轮询 catalog
  /// （模型下载可能数分钟；默认上限 [prepareTimeout]）→ 校验 maxAudioBytes →
  /// transcribe → 识别文本。
  ///
  /// [delay] 仅供测试注入（默认真实 sleep）。
  Future<String> speechDictate(
    Uint8List wav, {
    Duration pollInterval = const Duration(seconds: 2),
    Duration prepareTimeout = const Duration(minutes: 6),
    Future<void> Function(Duration)? delay,
  }) async {
    Future<void> wait(Duration d) =>
        delay != null ? delay(d) : Future<void>.delayed(d);
    final DshSpeechCatalog catalog;
    try {
      catalog = DshSpeechCatalog.fromMap(await speechCatalog());
    } on DshRpcException catch (e) {
      // #18 项 1：引擎未装语音插件时网关 404「not found」（活体实证：
      // voice-input bundle enabled=false installed=false → speech/* 不挂载）。
      // 报精确原因而不是笼统「transport failure」。
      if (e.code == 'transport' && e.message.contains('404')) {
        throw DshRpcException(
            'PC 引擎没有语音识别面（speech/catalog 404）——在引擎插件页安装'
            '「语音输入」实验包（dsh-experimental-voice-input-bundle）后重试；'
            '装好后首次使用会自动下载识别模型',
            code: 'speech_face_missing');
      }
      rethrow;
    }
    final providerId = catalog.selectionProviderId ??
        (catalog.providers.isEmpty ? null : catalog.providers.first.id);
    if (providerId == null || providerId.isEmpty) {
      throw DshRpcException('引擎没有可用的识别 provider（speech/catalog 为空）',
          code: 'speech_no_provider');
    }
    var provider = catalog.providerOf(providerId);
    if (provider != null && !provider.ready) {
      if (provider.failed) {
        throw DshRpcException(
            '识别模型准备失败：${provider.failedMessage ?? provider.phase}',
            code: 'speech_prepare_failed');
      }
      // 启动/加入 Host 侧准备任务（幂等），轮询 catalog 直到 ready。
      await speechPrepare(providerId);
      final deadline = DateTime.now().add(prepareTimeout);
      while (true) {
        await wait(pollInterval);
        if (DateTime.now().isAfter(deadline)) {
          throw DshRpcException('识别模型准备超时（>${prepareTimeout.inMinutes} 分钟）——'
              '可在 PC 引擎界面上查看下载进度',
              code: 'speech_prepare_timeout');
        }
        final c2 = DshSpeechCatalog.fromMap(await speechCatalog());
        provider = c2.providerOf(providerId);
        if (provider == null) {
          throw DshRpcException('识别 provider $providerId 已从 catalog 消失',
              code: 'speech_no_provider');
        }
        if (provider.ready) break;
        if (provider.failed) {
          throw DshRpcException(
              '识别模型准备失败：${provider.failedMessage ?? provider.phase}',
              code: 'speech_prepare_failed');
        }
      }
    }
    if (catalog.maxAudioBytes > 0 && wav.length > catalog.maxAudioBytes) {
      throw DshRpcException(
          '录音超过引擎上限（${wav.length} > ${catalog.maxAudioBytes} 字节）——缩短时长后重试',
          code: 'speech_too_large');
    }
    final r = await speechTranscribe(wav,
        providerId: providerId, language: catalog.selectionLanguage);
    return r['text']?.toString() ?? '';
  }

  // ---------------------------------------------------------------- 反馈

  /// `messageFeedback/put`：request{sessionId, messageId, rating, ifVersion, note?, category?}。
  Future<Map<String, dynamic>> putMessageFeedback(
    String sessionId,
    String messageId, {
    required bool positive,
    String? version,
    String? note,
    String? category,
  }) =>
      _obj('messageFeedback/put', {
        'request': {
          'sessionId': sessionId,
          'messageId': messageId,
          'rating': positive ? 'positive' : 'negative',
          'ifVersion': version,
          if (note != null) 'note': note,
          if (category != null) 'category': category,
        },
      });

  /// `messageFeedback/list`：request{sessionId}。
  Future<Object?> listMessageFeedback(String sessionId) =>
      _raw('messageFeedback/list', {'request': {'sessionId': sessionId}});

  /// `messageFeedback/delete`：request{sessionId, messageId}。
  Future<void> deleteMessageFeedback(String sessionId, String messageId) =>
      _void('messageFeedback/delete', {'request': {'sessionId': sessionId, 'messageId': messageId}});

  // ---------------------------------------------------------------- 账户

  /// `account/getState` → {status:"signed-out"|"credential-stored", links{usageUrl, topUpUrl}, attempt|null}。
  Future<Map<String, dynamic>> accountState() => _obj('account/getState', {});

  /// `account/watch` 流（无参）→ 同 getState 投影的增量。
  Stream<Object?> watchAccount() => openStream('account/watch', {});

  /// `account/getProfile`：client → null | {status:"ready", value{id,name,contact,avatarUrl?}} | {status:"failed"}。
  Future<Object?> accountProfile({String locale = 'zh-CN'}) =>
      _raw('account/getProfile', {'client': accountClient(locale: locale)});

  /// `account/getBalance`：client → null | {status:"ready", value[{currency, balance}], bonusWallets[]} | {status:"failed"}。
  Future<Object?> accountBalance({String locale = 'zh-CN'}) =>
      _raw('account/getBalance', {'client': accountClient(locale: locale)});

  /// `account/startSignIn`：client, callbackOrigin, loginSource → 含 attempt{authorizeUrl, …} 的投影。
  Future<Map<String, dynamic>> accountStartSignIn({
    required String callbackOrigin,
    String loginSource = 'web',
    String locale = 'zh-CN',
  }) =>
      _obj('account/startSignIn', {
        'client': accountClient(locale: locale),
        'callbackOrigin': callbackOrigin,
        'loginSource': loginSource,
      });

  /// `account/signOut`：client。
  Future<Map<String, dynamic>> accountSignOut({String locale = 'zh-CN'}) =>
      _obj('account/signOut', {'client': accountClient(locale: locale)});

  /// `account/getUnnotifiedBonuses`：client → {accountId, bonuses[]} | null。
  Future<Object?> accountBonuses({String locale = 'zh-CN'}) =>
      _raw('account/getUnnotifiedBonuses', {'client': accountClient(locale: locale)});

  // ------------------------------------------------------------ 模型供应商

  /// `llm/listProviders`（无参）→ [{id, name}]（已注册适配器的供应商）。
  Future<List<dynamic>> listProviders() => _list('llm/listProviders', {});

  /// `llm/listConfigurableProviders`（无参）→ [{provider, displayName, settingsNs, settingsPath, declared, …}]。
  Future<List<dynamic>> listConfigurableProviders() => _list('llm/listConfigurableProviders', {});

  /// `llm/discoverModels`：settingsNs, request{provider, baseURL, api, apiKey} → [{id, name, contextWindow, maxTokens, inputModalities}]。
  Future<List<dynamic>> discoverModels(
    String settingsNs, {
    required String provider,
    required String baseURL,
    required String api,
    required String apiKey,
  }) =>
      _list('llm/discoverModels', {
        'settingsNs': settingsNs,
        'request': {'provider': provider, 'baseURL': baseURL, 'api': api, 'apiKey': apiKey},
      });

  // ------------------------------------------------------------ 设置/凭据

  /// `settings/describe`（无参）→ {writable, hasDocument, namespaces[{ns, schema, value, base, user, secrets, revision}]}。
  Future<Map<String, dynamic>> settingsDescribe() => _obj('settings/describe', {});

  /// `settings/update` 等「ns + patch」类端点的原始透传。
  Future<void> settingsCall(String endpoint, Map<String, Object?> args) => _void(endpoint, args);

  // ------------------------------------------------------------- 定时任务

  /// `schedule/catalog`（无参）→ 全部活跃/非活跃提醒。
  Future<List<dynamic>> scheduleCatalog() => _list('schedule/catalog', {});

  /// `schedule/list`：request{sessionId} → 该会话活跃任务。
  Future<List<dynamic>> scheduleList(String sessionId) =>
      _list('schedule/list', {'request': {'sessionId': sessionId}});

  /// `schedule/delete`：request{id, sessionId} → {id, deleted, code?}。
  Future<Map<String, dynamic>> scheduleDelete(String sessionId, String id) =>
      _obj('schedule/delete', {'request': {'id': id, 'sessionId': sessionId}});

  /// `schedule/history`：request{limit(1..100), sessionId, id?, before?} → 投递历史。
  Future<Object?> scheduleHistory(String sessionId, {int limit = 30, String? id, String? before}) =>
      _raw('schedule/history', {
        'request': {'limit': limit, 'sessionId': sessionId, if (id != null) 'id': id, if (before != null) 'before': before},
      });

  /// `schedule/update`：request{expected, id, sessionId, change?, title?, prompt?}（任务类型多样，整体透传）。
  Future<Object?> scheduleUpdate(Map<String, dynamic> request) =>
      _raw('schedule/update', {'request': request});

  // ------------------------------------------------------------- 子智能体

  /// `subagents/prompt`：request{requestId, parentSessionId, childSessionId, mode:"continuable", delivery, content}
  /// → {messageId}（content 仅 text / image）。
  Future<String> subagentPrompt(
    String parentSessionId,
    String childSessionId, {
    required List<Map<String, dynamic>> content,
    bool steer = false,
  }) async {
    final v = await _obj('subagents/prompt', {
      'request': {
        'requestId': DateTime.now().microsecondsSinceEpoch.toString(),
        'parentSessionId': parentSessionId,
        'childSessionId': childSessionId,
        'mode': 'continuable',
        'delivery': steer ? 'steer' : 'queue',
        'content': content,
      },
    });
    return v['messageId']?.toString() ?? '';
  }

  /// `subagents/interruptByParent`：childSessionId, parentSessionId, mode → {accepted}。
  Future<bool> interruptSubagent(String parentSessionId, String childSessionId, {String mode = 'continuable'}) async =>
      (await _obj('subagents/interruptByParent', {
        'childSessionId': childSessionId,
        'parentSessionId': parentSessionId,
        'mode': mode,
      }))['accepted'] ==
      true;

  // ------------------------------------------------------------ 思维翻译

  /// `cotTranslation/limits`（无参）→ {maxTextChars, preferences{provider, targetLanguage}, availableProviders[]}。
  Future<Map<String, dynamic>> cotTranslationLimits() => _obj('cotTranslation/limits', {});

  /// `cotTranslation/translate`：request{text, targetLanguage, sourceLanguage?, provider?, sessionId?}。
  Future<Map<String, dynamic>> cotTranslate(String text, String targetLanguage, {String? sessionId}) =>
      _obj('cotTranslation/translate', {
        'request': {'text': text, 'targetLanguage': targetLanguage, if (sessionId != null) 'sessionId': sessionId},
      });
}


// ------------------------------------------------------------ speech/* 投影

/// speech/providers 单项投影（官方 web 客户端 voice-input 同源形状）。
class DshSpeechProvider {
  DshSpeechProvider.fromMap(Map<String, dynamic> m)
      : id = m['id']?.toString() ?? '',
        name = m['name']?.toString() ?? '',
        location = m['location']?.toString() ?? '',
        languages = [
          for (final l in (m['languages'] as List? ?? const [])) l.toString(),
        ],
        phase = switch (m['preparation']) {
          Map p => p['phase']?.toString() ?? 'unprepared',
          _ => 'unprepared',
        },
        downloadCompletedBytes = switch (m['preparation']) {
          Map p => (p['completedBytes'] as num?)?.toInt(),
          _ => null,
        },
        downloadTotalBytes = switch (m['preparation']) {
          Map p => (p['totalBytes'] as num?)?.toInt(),
          _ => null,
        },
        failedMessage = switch (m['preparation']) {
          Map p => p['message']?.toString(),
          _ => null,
        };

  final String id;
  final String name;
  final String location; // 'host-local' | 'cloud'
  final List<String> languages;

  /// ready|unprepared|standby|checking|loading|downloading|waking|failed|cancelled|cancelling
  final String phase;
  final int? downloadCompletedBytes;
  final int? downloadTotalBytes;
  final String? failedMessage;

  bool get ready => phase == 'ready';
  bool get failed => phase == 'failed';

  /// 下载进度 0–100（非 downloading 态为 null）。
  int? get downloadPercent =>
      (downloadCompletedBytes != null &&
              downloadTotalBytes != null &&
              downloadTotalBytes! > 0)
          ? ((downloadCompletedBytes! / downloadTotalBytes!) * 100)
              .clamp(0, 100)
              .round()
          : null;
}

/// speech/catalog 投影：providers + 引擎侧持久的选择 + 音频限制。
class DshSpeechCatalog {
  DshSpeechCatalog.fromMap(Map<String, dynamic> m)
      : maxAudioBytes = (m['maxAudioBytes'] as num?)?.toInt() ?? 0,
        maxDurationSeconds = (m['maxDurationSeconds'] as num?)?.toDouble() ?? 0,
        providers = [
          if (m['providers'] is List)
            for (final p in m['providers'] as List)
              if (p is Map<String, dynamic>) DshSpeechProvider.fromMap(p),
        ],
        selectionProviderId = switch (m['selection']) {
          Map s => s['providerId']?.toString(),
          _ => null,
        },
        selectionLanguage = switch (m['selection']) {
          Map s => s['language']?.toString(),
          _ => null,
        };

  final int maxAudioBytes;
  final double maxDurationSeconds;
  final List<DshSpeechProvider> providers;
  final String? selectionProviderId;
  final String? selectionLanguage;

  DshSpeechProvider? providerOf(String? id) {
    for (final p in providers) {
      if (p.id == id) return p;
    }
    return null;
  }
}
