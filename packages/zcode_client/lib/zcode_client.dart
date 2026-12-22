/// ZCode 协议客户端包 —— 纯 Dart，不依赖 Flutter。
///
/// 已实现（有 ground truth，asar/官方前端 bundle/文档实证）：
/// - V1/V2 双代配对 URL 解析（[tryParsePairUrl]）
/// - V2 云 relay：一次性 token 获取（需 z.ai JWT）、auth_init/auth_ack 握手、
///   pair_status 心跳（5s±20%）、KICKED 终态、指数退避重连
/// - z.ai OAuth 登录（docs/phase0/09：authorize/token 交换/回调解析，
///   官方前端 bundle 现场提取 + 双端点活体验证）
/// - Layer 2 rpc-frame 分片/重组（asar chunk-YNR7T4V4 schema + 常量实证：
///   1MB/片上限、16MB、64 片、CRC32 hex8、30s 组装超时、必须回 ack）
/// - Layer 3 IPC 二进制编解码（varint + 类型标签 + 100/101/102/103、
///   200-204 帧；通道枚举 asar 印证）
/// - Layer 4 Conversation V4（conversation_v4.dart，snapshot/deltas/命令）
library;

export 'src/channel_client.dart';
export 'src/conversation_v4.dart';
export 'src/crc32.dart';
export 'src/ipc_codec.dart';
export 'src/oauth.dart';
export 'src/pair_url.dart';
export 'src/relay_v2.dart';
export 'src/rpc_frame.dart';
