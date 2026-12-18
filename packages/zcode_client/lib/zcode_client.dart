/// ZCode 协议客户端包 —— 纯 Dart，不依赖 Flutter。
///
/// 已实现（有 ground truth，asar/文档实证）：
/// - V1/V2 双代配对 URL 解析（[tryParsePairUrl]）
/// - V2 云 relay：一次性 token 获取（需 z.ai JWT，实测 401 确认）、
///   auth_init/auth_ack 握手、pair_status 心跳（5s±20%）、KICKED 终态、
///   指数退避重连（asar RetryPolicy 同参）
///
/// 占位（协议细节待实测补全，Phase 3 现场验证）：
/// - Layer 2 rpc-frame 分片重组（常量已文档化：512KB/片、16MB 上限、64 片、CRC32+ack）
/// - Layer 3 IPC 二进制编解码（7-bit varint + 类型标签，通道枚举已文档化）
/// - Layer 4 Conversation V4 RPC（envelope/CAS/resolveInteraction 已文档化）
///   —— app 层 [投影接口] 消费 data{payload} 帧并映射统一事件流
library;

export 'src/pair_url.dart';
export 'src/relay_v2.dart';
