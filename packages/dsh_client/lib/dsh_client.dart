/// DSH WebUI 协议客户端。
///
/// 协议基准：docs/phase0/07-dsh-protocol-ground-truth.md（源码级 + 活体验证）。
/// - 认证：GET /?token=… → 303 + Set-Cookie（dsh-auth-<hash>=v1.…，30 天）
/// - Unary：POST /api/<endpoint> 信封 client-request/server-response，业务结果全 200
/// - 流式：WS /api/remote.mux，open/item/end/cancel 四帧 exact-keys；
///   `$events` 流首帧为服务端 ready{clientId,host}，waterfall 事件需经
///   POST /api/$events/result 应答。
library dsh_client;

export 'src/auth.dart';
export 'src/client.dart';
export 'src/events.dart';
export 'src/launch_url.dart';
export 'src/log_events.dart';
export 'src/mux.dart';
export 'src/models.dart';
export 'src/parity_api.dart';
export 'src/rpc.dart';
