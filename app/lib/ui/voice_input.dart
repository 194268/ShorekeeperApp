import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// 语音输入共享助手（复测 #15 项 5）。
///
/// 背景：`speech_to_text` 的 Android SpeechRecognizer 需要 `RECORD_AUDIO`
/// 权限——旧 manifest 一直缺它，DSH 的语音入口 `initialize()` 必失败，
/// 「每个平台的语音输入都没做」的真正根因。权限补上后，四平台共用本助手：
/// - 首次点按 = 初始化（系统弹麦克风授权）+ 开始听写；
/// - 再点 = 停止；
/// - 识别结果**填入输入框，不自动发送**（对齐 dsh-Go C-07）；
/// - 无权限/不可用 → [onError] 降级提示（UI 侧各自接 SkToast）。
class SkVoice {
  SkVoice._();

  static final stt.SpeechToText _speech = stt.SpeechToText();

  static bool get isListening => _speech.isListening;

  /// 切换听写状态。返回是否处于监听中（调用方 setState 用）。
  static Future<bool> toggle(
    TextEditingController target, {
    String localeId = 'zh_CN',
    required void Function(String message) onError,
  }) async {
    try {
      if (!_speech.isListening) {
        final ok = await _speech.initialize();
        if (!ok) {
          onError('设备不支持语音识别（或未授予麦克风权限）');
          return false;
        }
        await _speech.listen(
          localeId: localeId,
          onResult: (r) {
            final t = r.recognizedWords;
            if (t.isNotEmpty) {
              target
                ..text = t
                ..selection = TextSelection.collapsed(offset: t.length);
            }
          },
        );
        return true;
      }
      await _speech.stop();
      return false;
    } catch (e) {
      onError('语音初始化失败：$e');
      return false;
    }
  }
}
