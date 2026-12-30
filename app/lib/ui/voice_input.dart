import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'toast.dart';

/// 语音输入共享助手（复测 #15 项 5 引入；复测 #16 全面重写）。
///
/// 复测 #16 根因链（插件源码级实证，speech_to_text 7.5.0
/// `SpeechToTextPlugin.kt`）：
/// 1. 旧 manifest 缺 `RECORD_AUDIO`（上一轮已补）；
/// 2. **旧 manifest 缺 `<queries>` 的 `android.speech.RecognitionService`
///    intent 声明**——targetSDK 30+ 包可见性过滤使
///    `SpeechRecognizer.isRecognitionAvailable()` 的 queryIntentActivities
///    恒为空 → `initialize()` 抛 `recognizer_not_available`，即使麦克风权限
///    已授权也必失败。真机「初始化失败」的真根因（上一轮补权限后仍失败）。
/// 3. 权限弹窗由插件在 initialize 时拉起（Android 13+ 的 POST_NOTIFICATIONS
///    同款运行时弹窗），拒绝/永久拒绝 → initialize 返回 false；
/// 4. 旧实现没给 initialize 注册 onError 回调——听写期错误（网络/超时/
///    无匹配）全被吞。
///
/// 行为约定（对齐 dsh-Go C-07）：
/// - 点按开始 → 再点停止；识别结果**填入输入框，不自动发送**；
/// - 失败分类到可操作原因：无权限（点提示跳系统设置）/ 无识别服务引擎 /
///   引擎不支持 / 听写期错误（网络等），不再笼统报「初始化失败」；
/// - 提示统一走 [SkToast]（平台标注轻提示），权限类失败点按直达设置页。
class SkVoice {
  SkVoice._();

  static final stt.SpeechToText _speech = stt.SpeechToText();

  /// 设备语音 locale 缓存（zh_CN 支持时优先；否则跟随系统）。
  static Future<String?>? _localeResolve;

  static bool get isListening => _speech.isListening;

  /// 听写期错误码 → 可操作中文（码表 = 插件 SpeechRecognizer 错误映射）。
  static String _listenErrorText(String code) => switch (code) {
        'error_no_match' || 'no_match' => '没有听清——请靠近一点、放慢语速再试',
        'error_speech_timeout' || 'speech_timeout' =>
          '没检测到说话——点按麦克风后再开口',
        'error_network' || 'error_network_timeout' =>
          '语音识别服务网络不通（多数引擎走云端识别）——检查网络后重试',
        'error_insufficient_permissions' || 'error_permission_denied' =>
          '麦克风权限不足——请在系统设置里允许「守岸人」使用麦克风',
        'error_audio' => '录音出错（可能被其他应用占用麦克风）——关闭占用后重试',
        'error_server' => '识别服务端出错——稍后再试',
        'speech_does_not_match_locale' => '所选语言不受当前识别引擎支持',
        _ => '语音识别出错：$code',
      };

  /// 解析设备可用的听写 locale：优先 zh_CN（设备上报可能是 zh_CN / zh-CN
  /// 两种形式，统一归一后比对），不存在则跟随系统，再不行不传。
  /// 仅在 initialize 成功后调用（插件要求）。
  static Future<String?> _resolveLocale() {
    return _localeResolve ??= () async {
      if (!Platform.isAndroid && !Platform.isIOS) return null;
      try {
        for (final l in await _speech.locales()) {
          if (l.localeId.toLowerCase().replaceAll('-', '_') == 'zh_cn') {
            return 'zh_CN';
          }
        }
        return (await _speech.systemLocale())?.localeId;
      } catch (_) {
        return null;
      }
    }();
  }

  /// 切换听写状态。返回是否处于监听中（调用方 setState 用）。
  ///
  /// 失败统一经 [SkToast] 透出（带 [platform] 标注；错误态红色胶囊），
  /// 权限类失败的提示**可点按直达系统设置**。
  static Future<bool> toggle(
    BuildContext context, {
    required TextEditingController target,
    String platform = '语音',
    String localeId = 'zh_CN',
  }) async {
    void report(String message, {bool openSettings = false}) {
      if (!context.mounted) return;
      SkToast.show(context,
          platform: platform, message: message, error: true,
          onTap: openSettings ? openPermissionSettings : null);
    }

    try {
      if (!_speech.isListening) {
        // initialize 同时负责运行时权限弹窗（无权限时插件自己拉）。
        // 注册 onError：听写期错误（网络/超时/无匹配）不再被吞。
        final ok = await _speech.initialize(
          onError: (e) {
            report(_listenErrorText(e.errorMsg));
          },
          onStatus: (_) {},
        );
        if (!ok) {
          // 弹窗被拒（含永久拒绝——Android 不再弹，直接返回 false）。
          report(_permissionDeniedText(), openSettings: true);
          return false;
        }
        await _speech.listen(
          onResult: (r) {
            final t = r.recognizedWords;
            if (t.isNotEmpty) {
              target
                ..text = t
                ..selection = TextSelection.collapsed(offset: t.length);
            }
          },
          // 听写结果实时填输入框；永久错误自动取消并经 onError 透出。
          listenOptions: stt.SpeechListenOptions(
            partialResults: true,
            cancelOnError: true,
            localeId: await _resolveLocale() ?? localeId,
          ),
        );
        return true;
      }
      await _speech.stop();
      return false;
    } on PlatformException catch (e) {
      report(_initExceptionText(e), openSettings: _isPermissionCode(e.code));
      return false;
    } catch (e) {
      report('语音初始化失败：$e');
      return false;
    }
  }

  static bool _isPermissionCode(String code) =>
      code == 'error_insufficient_permissions' ||
      code == 'error_permission_denied';

  /// 「initialize 返回 false」= 权限弹窗被拒（含永久拒绝）。
  static String _permissionDeniedText() =>
      '麦克风权限未授予——语音听写需要录音权限。点按本提示打开系统设置，'
      '在 应用 → 权限 里允许「麦克风」后回来重试。';

  /// initialize 抛的 PlatformException 分类（逐一对应插件错误路径）。
  static String _initExceptionText(PlatformException e) => switch (e.code) {
        'recognizer_not_available' =>
          // queryIntentActivities(RecognitionService) 为空 = 设备没有识别
          // 服务，或 manifest 缺 <queries>（本轮已修——再遇到即设备侧无引擎）。
          '本机没有可用的语音识别服务：未安装/未启用语音识别引擎'
              '（部分国产 ROM 不预装 Google 语音服务）。'
              '可在系统设置里启用「Google 语音识别」或安装讯飞等引擎后重试。',
        'missing_context' => '语音识别上下文丢失——请重启 App 后再试',
        _ => '语音初始化失败：${e.code} ${e.message ?? ''}',
      };

  /// 从失败提示一键跳系统设置的应用详情页（权限页入口）。
  static Future<void> openPermissionSettings() async {
    try {
      const ch = MethodChannel('shorekeeper/guard');
      await ch.invokeMethod('openAppSettings');
    } catch (_) {
      // 通道不可达（如桌面/测试环境）——静默；提示文案已给出手动路径。
    }
  }
}
