// ZCode V2 云 relay 活体探针（分级：auth → bootstrap → bridge → rpc）
// 用法: dart run tool/zcode_live_probe.dart <stage> [--seconds=25]
//   stage ∈ auth | bootstrap | bridge | rpc
// 凭据只从 need/ 运行时读取，绝不打印 JWT/token 本身；全程硬超时。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:zcode_client/zcode_client.dart';

const needDir = r'D:\VCP\ShorekeeperApp\need';

String _mask(dynamic v) {
  final s = v.toString();
  if (s.length <= 12) return s;
  return '${s.substring(0, 6)}…(${s.length})';
}

Future<void> main(List<String> args) async {
  final stage = args.isEmpty ? 'auth' : args.first;
  final seconds = int.tryParse(
          args.where((a) => a.startsWith('--seconds=')).firstOrNull?.split('=')[1] ??
              '') ??
      25;
  final jwtRaw = File('$needDir\\可用的zcodejwtwoken.txt').readAsStringSync();
  final jwt = RegExp(r'Bearer\s+([A-Za-z0-9._-]+)').firstMatch(jwtRaw)?.group(1);
  if (jwt == null) {
    print('NO_JWT');
    exit(2);
  }
  final pairRaw = File('$needDir\\zcodeurl.txt').readAsStringSync();
  final pair = tryParsePairUrl(pairRaw);
  if (pair == null) {
    print('NO_PAIR');
    exit(2);
  }
  print('jwt: ${_mask(jwt)} dots=${jwt.split('.').length - 1}');
  print('pair: V${pair.version} sid=${pair.sid} mid=${pair.mid}');

  final budget = Timer(Duration(seconds: seconds + 20), () {
    print('PROBE_TIMEOUT');
    exit(3);
  });

  // ① terminal token
  final token = await StaticJwtTokenProvider(jwt)
      .fetchToken(ZcodeRelayV2.defaultApiOrigin)
      .timeout(const Duration(seconds: 15));
  print('terminal token ok: ${_mask(token)}');

  // ② WS + auth_init
  final wsBase = ZcodeRelayV2.defaultApiOrigin.replaceFirst(RegExp('^http'), 'ws');
  final ws = await WebSocket.connect('$wsBase${ZcodeRelayV2.relayWsPath}?token=$token')
      .timeout(const Duration(seconds: 15));
  print('ws connected');
  int ts() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  void send(Map<String, dynamic> f) {
    ws.add(jsonEncode(f));
    final shown = jsonEncode(f);
    print('→ ${shown.length > 400 ? '${shown.substring(0, 400)}…' : shown}');
  }

  void sendData(Map<String, dynamic> payload) =>
      send({'type': 'data', 'payload': payload, 'client_ts': ts()});

  var matched = false;
  var bootstrapped = false;
  var bridged = false;
  String? bridgeSessionId;
  String? workspaceKey;
  String? terminalSessionId = 'sk-probe-${ts()}';
  int rid = 0;
  String nrid() => 'req-${++rid}';

  // 心跳
  Timer? hb;
  final sub = ws.listen((data) {
    if (data is! String) {
      print('← (binary ${data.runtimeType})');
      return;
    }
    final j = jsonDecode(data) as Map<String, dynamic>;
    final type = j['type'];
    final payload = j['payload'];
    final zt = payload is Map ? payload['zcode_type'] : null;
    print('← $type${zt != null ? ' / $zt' : ''} '
        '${data.length > 700 ? '${data.substring(0, 700)}…(${data.length})' : data}');
    if (type == 'auth_ack') {
      matched = j['pair_status'] == 'matched';
      if (matched && stage != 'auth') {
        sendData({
          'zcode_type': 'bootstrap-request',
          'requestId': nrid(),
          'terminalClientSessionId': terminalSessionId,
        });
      }
      hb = Timer.periodic(const Duration(seconds: 5), (_) {
        send({'type': 'pair_status_query', 'client_ts': ts()});
      });
    } else if (type == 'pair_status_ack' && j['pair_status'] == 'matched' && !matched) {
      matched = true;
      if (stage != 'auth') {
        sendData({
          'zcode_type': 'bootstrap-request',
          'requestId': nrid(),
          'terminalClientSessionId': terminalSessionId,
        });
      }
    } else if (zt == 'bootstrap-response' && !bootstrapped) {
      bootstrapped = true;
      final result = payload['result'] as Map<String, dynamic>?;
      final wsList = result?['workspaces'];
      print('   workspaces: ${wsList is List ? wsList.length : wsList}');
      if (wsList is List && wsList.isNotEmpty) {
        final first = wsList.first as Map<String, dynamic>;
        print('   first ws keys: ${first.keys.toList()}');
        workspaceKey = first['workspaceKey']?.toString() ??
            first['workspacePath']?.toString();
        print('   workspaceKey=${_mask(workspaceKey)} label=${first['label']}');
      }
      if (stage == 'bridge' || stage == 'rpc') {
        // 开桥
        bridgeSessionId = 'bridge-probe-${ts()}';
        sendData({
          'zcode_type': 'workspace-bridge-open',
          'requestId': nrid(),
          'terminalClientSessionId': terminalSessionId,
          'bridgeSessionId': bridgeSessionId,
          'workspaceKey': workspaceKey,
        });
      }
    } else if (zt == 'workspace-bridge-ready' && !bridged) {
      bridged = true;
      print('   bridge ready: ${jsonEncode(payload).substring(0, payload.toString().length.clamp(0, 600))}');
      if (stage == 'rpc') {
        _tryRpc(sendData, bridgeSessionId!, seq: 1, binary: false);
      }
    } else if (zt == 'rpc-frame') {
      // 入站分片：直接打印解码后的前段（探针不做完整重组）
      try {
        final bytes = base64Decode(payload['dataBase64'] as String);
        final isJson = bytes.isNotEmpty && (bytes.first == 0x7B || bytes.first == 0x5B);
        print('   rpc-frame idx=${payload['fragmentIndex']}/${payload['fragmentCount']} '
            'bytes=${bytes.length} seq=${payload['seq']} msgSeq=${payload['messageSeq']} '
            'utf8ok=${isJson}');
        final txt = utf8.decode(bytes, allowMalformed: true);
        print('   head: ${txt.substring(0, txt.length.clamp(0, 500))}');
        if (bytes.isNotEmpty && !isJson) {
          print('   hex head: ${bytes.take(24).map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}');
        }
      } catch (e) {
        print('   rpc-frame decode err: $e');
      }
      // 回 ack
      sendData({
        'zcode_type': 'rpc-frame-ack',
        'bridgeSessionId': payload['bridgeSessionId'],
        'ackMessageSeq': payload['messageSeq'],
      });
    }
  }, onError: (Object e) {
    print('ws error: $e');
  }, onDone: () {
    print('ws closed');
  });

  send({
    'type': 'auth_init',
    'device_sid': pair.sid,
    'meta': {'platform': 'android', 'version': '1.0', 'name': 'shorekeeper-probe'},
    'client_ts': ts(),
  });

  await Future<void>.delayed(Duration(seconds: seconds));
  hb?.cancel();
  budget.cancel();
  await sub.cancel();
  await ws.close();
  exit(0);
}

void _tryRpc(void Function(Map<String, dynamic>) sendData, String bridgeSessionId,
    {required int seq, required bool binary}) {
  // A. JSON-RPC 文本：helloConversationV4
  final env = utf8.encode(jsonEncode({
    'id': 1,
    'method': 'helloConversationV4',
    'params': const <String, dynamic>{},
  }));
  sendData({
    'zcode_type': 'rpc-frame',
    'bridgeSessionId': bridgeSessionId,
    'seq': seq,
    'messageSeq': 1,
    'fragmentIndex': 0,
    'fragmentCount': 1,
    'messageBytes': env.length,
    'checksum': {'algorithm': 'crc32', 'value': crc32Hex(Uint8List.fromList(env))},
    'dataBase64': base64Encode(env),
  });
}
