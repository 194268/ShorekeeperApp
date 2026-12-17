/// ShorekeeperApp 统一适配器层。
///
/// UI 只 import 本包 —— 任何平台协议细节（DSH/ZCode/Antigravity）都封在各自的
/// client 包与适配器实现里，绝不漏进 widget 层。
library shorekeeper_core;

export 'src/adapter.dart';
export 'src/events.dart';
export 'src/models.dart';
export 'src/registry.dart';
export 'src/vault.dart';
