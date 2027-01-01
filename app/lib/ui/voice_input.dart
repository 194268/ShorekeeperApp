import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'toast.dart';

/// 录音抽象（测试注入点）：真实实现走 `record` 插件（平台 AudioRecord /
/// AVAudioRecorder，零 Google 依赖），产出 16kHz 单声道 PCM16 WAV。
abstract class SkWavRecorder {
  /// 麦克风权限（必要时拉起系统授权弹窗）。
  Future<bool> ensurePermission();

  /// 开始录音。
  Future<void> start();

  /// 停止并返回完整 WAV 字节（空录音返回 null）。
  Future<Uint8List?> stop();

  /// 丢弃录音。
  Future<void> cancel();
}

/// `record` 插件实现：16kHz 单声道 WAV（引擎 canonical 形状，官方 web
/// voice-input 客户端同款参数）。
class SkWavRecorderImpl implements SkWavRecorder {
  AudioRecorder? _recorder;
  String? _path;

  @override
  Future<bool> ensurePermission() async {
    try {
      return await (_recorder ??= AudioRecorder()).hasPermission();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> start() async {
    final rec = _recorder ??= AudioRecorder();
    _path =
        '${Directory.systemTemp.path}/sk_dictate_${DateTime.now().microsecondsSinceEpoch}.wav';
    await rec.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: _path!,
    );
  }

  @override
  Future<Uint8List?> stop() async {
    final path = _path;
    try {
      final stopped = await (_recorder?.stop() ?? Future<bool>.value(false));
      if (stopped != true || path == null) return null;
      final f = File(path);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      try {
        await f.delete();
      } catch (_) {}
      return bytes.isEmpty ? null : bytes;
    } finally {
      _path = null;
    }
  }

  @override
  Future<void> cancel() async {
    final path = _path;
    try {
      await _recorder?.stop();
    } catch (_) {}
    _path = null;
    if (path != null) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
  }
}

/// 语音输入共享助手（复测 #15 项 5 引入；#16 权限/queries；#17 全面重写）。
///
/// #17 根因链补全（插件源码级实证，speech_to_text 7.5.0
/// `SpeechToTextPlugin.kt completeInitialize`）：
/// - `isRecognitionAvailable()` == false 时插件抛 PlatformException
///   **`recognizerNotAvailable`（camelCase 枚举 name）**——#16 的分类器按
///   snake_case 匹配永远落空 → 真机一直吃笼统文案「语音初始化失败」；
/// - 该错误 = 设备上**没有任何** `android.speech.RecognitionService` 引擎
///   （国产 ROM 无 GMS 常态）——装引擎的指引对这类设备无解（Play 商店本身
///   不可用）。
///
/// #17 方案 = **两级引擎链**：
/// 1. 系统 RecognitionService（speech_to_text）——有引擎的设备零成本可用；
/// 2. **DSH 引擎识别后备**（`speech/transcribe`，PC 侧 SenseVoice 本地模型）：
///    本机 `record` 插件录音（16kHz 单声道 WAV）→ 上传 → 文本回填输入框。
///    与手机 ROM 完全解耦——没有识别服务的设备从此真正可用。
///    （引擎面 = @deepseek-ai/dsh-experimental-api-speech-to-text；官方 web
///    客户端 voice-input 插件同源流程，VCPChat 的识别器依赖 Chrome Web Speech
///    即 Google 云端，用户网络不可达——不采用。）
///
/// 行为约定（对齐 dsh-Go C-07）：点按开始 → 再点停止；识别结果**填输入框
/// 不自动发送**；失败分类到可操作原因，权限类点按直达系统设置。
class SkVoice {
  SkVoice._();

  static final stt.SpeechToText _speech = stt.SpeechToText();

  /// 设备语音 locale 缓存（zh_CN 支持时优先；否则跟随系统）。
  static Future<String?>? _localeResolve;

  /// 录音器工厂（测试注入）。
  ///
  /// #18 项 1 根因修复：上一轮实现了 [SkWavRecorderImpl] 却**从未接线**——
  /// 生产环境 factory 恒为 null，真机无识别引擎时永远弹「语音后备不可用
  /// （本机录音组件缺失）」。现取值处默认回落到插件实现。
  static SkWavRecorder Function()? recorderFactory;
  static SkWavRecorder Function() get effectiveRecorderFactory =>
      recorderFactory ?? SkWavRecorderImpl.new;

  /// DSH 引擎听写后备：WAV → 文本（AppController 装配 = dsh.speechDictate）。
  static Future<String> Function(Uint8List wav)? remoteStt;

  /// 后备路径可用性（DSH 已连接时为真）。
  static bool Function()? remoteSttAvailable;

  /// 后备路径是否实际可用（有注入 + DSH 已连接）。
  static bool get remoteReady {
    final ok = remoteSttAvailable;
    return remoteStt != null && (ok == null || ok());
  }

  /// 远程录音态（与系统 STT 的 isListening 合并成按钮的「听写中」态）。
  static bool _remoteRecording = false;

  /// 当前录音器实例（start/stop 必须同一实例）。
  static SkWavRecorder? _activeRecorder;

  /// 听写计时器（远程路径 60s 硬上限——引擎 maxDurationSeconds 官方默认量级）。
  static Timer? _remoteTimer;

  static bool get isListening => _speech.isListening || _remoteRecording;

  /// #16/#17：听写期错误码 → 可操作中文。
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

  /// 初始化错误分类（纯函数，测试锚点）。
  ///
  /// 插件实际抛出的 code 是 **camelCase 枚举 name**（`recognizerNotAvailable`/
  /// `missingContext`）——#16 按蛇形匹配永远落空的直接教训；两种形式都接。
  static SkInitFailure classifyInitCode(String code) {
    switch (code) {
      case 'recognizerNotAvailable' || 'recognizer_not_available':
        return SkInitFailure.noRecognizer;
      case 'missingContext' || 'missing_context':
        return SkInitFailure.missingContext;
      case 'error_insufficient_permissions' || 'error_permission_denied':
        return SkInitFailure.permission;
      default:
        return SkInitFailure.unknown;
    }
  }

  /// 无识别服务时的指引（remoteReady 时由调用方改写为「自动切引擎后备」）。
  static String noRecognizerText({required bool remoteReady}) {
    if (remoteReady) {
      return '本机没有语音识别服务——改用 PC 引擎识别（SenseVoice 本地）';
    }
    return '本机没有可用的语音识别服务，且 DSH 未连接（PC 引擎识别后备不可用）。'
        '连接 DSH 后语音自动走 PC 侧 SenseVoice 本地识别；'
        '或安装讯飞输入法等带识别引擎的应用后重试。';
  }

  /// 切换听写状态。返回是否处于监听/录音中（调用方 setState 用）。
  ///
  /// 失败统一经 [SkToast] 透出（带 [platform] 标注；错误态红色胶囊），
  /// 权限类失败的提示**可点按直达系统设置**。
  static Future<bool> toggle(
    BuildContext context, {
    required TextEditingController target,
    String platform = '语音',
    String localeId = 'zh_CN',
  }) async {
    void report(String message, {bool error = true, bool openSettings = false}) {
      if (!context.mounted) return;
      SkToast.show(context,
          platform: platform, message: message, error: error,
          onTap: openSettings ? openPermissionSettings : null);
    }

    // —— 录音中（远程路径）→ 停止并转写 ——
    if (_remoteRecording) {
      await _finishRemote(target, report);
      return false;
    }

    // —— 系统 STT 听写中 → 停止 ——
    if (_speech.isListening) {
      await _speech.stop();
      return false;
    }

    // —— 开始：先试系统 RecognitionService ——
    try {
      final ok = await _speech.initialize(
        onError: (e) {
          report(_listenErrorText(e.errorMsg));
        },
        onStatus: (_) {},
      );
      if (ok) {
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
      // initialize == false：权限弹窗被拒（含永久拒绝）。
      report(_permissionDeniedText(), openSettings: true);
      return false;
    } on PlatformException catch (e) {
      final failure = classifyInitCode(e.code);
      if (failure == SkInitFailure.noRecognizer && remoteReady) {
        // 设备无识别引擎 → DSH 引擎后备（PC 侧 SenseVoice，ROM 解耦）。
        return _startRemote(target, report);
      }
      report(_initFailureText(failure, e));
      if (failure == SkInitFailure.permission) {
        openPermissionSettings();
      }
      return false;
    } catch (e) {
      report('语音初始化失败：$e');
      return false;
    }
  }

  /// 初始化失败 → 可操作文案（#17：camelCase 码先分类再转译）。
  static String _initFailureText(SkInitFailure failure, PlatformException e) =>
      switch (failure) {
        SkInitFailure.noRecognizer =>
          noRecognizerText(remoteReady: remoteReady),
        SkInitFailure.missingContext => '语音识别上下文丢失——请重启 App 后再试',
        SkInitFailure.permission => _permissionDeniedText(),
        SkInitFailure.unknown =>
          '语音初始化失败：${e.code} ${e.message ?? ''}',
      };

  static String _permissionDeniedText() =>
      '麦克风权限未授予——语音听写需要录音权限。点按本提示打开系统设置，'
      '在 应用 → 权限 里允许「麦克风」后回来重试。';

  // ---------------- DSH 引擎后备路径（record → speech/transcribe） ----------------

  static Future<bool> _startRemote(
    TextEditingController target,
    void Function(String, {bool error, bool openSettings}) report,
  ) async {
    final rec = effectiveRecorderFactory();
    if (!await rec.ensurePermission()) {
      report(_permissionDeniedText(), openSettings: true);
      return false;
    }
    try {
      await rec.start();
    } catch (e) {
      report('录音启动失败：$e（可能被其他应用占用麦克风）');
      return false;
    }
    _activeRecorder = rec;
    _remoteRecording = true;
    // 60s 硬上限：到点自动收束转写（引擎 maxDurationSeconds 同量级）。
    _remoteTimer = Timer(const Duration(seconds: 60), () {
      _finishRemote(target, report);
    });
    return true;
  }

  static Future<void> _finishRemote(
    TextEditingController target,
    void Function(String, {bool error, bool openSettings}) report,
  ) async {
    _remoteTimer?.cancel();
    _remoteTimer = null;
    _remoteRecording = false;
    final stt_ = remoteStt;
    final rec = _activeRecorder;
    _activeRecorder = null;
    if (stt_ == null || rec == null) return;
    Uint8List? wav;
    try {
      wav = await rec.stop();
    } catch (e) {
      report('录音读取失败：$e');
      return;
    }
    if (wav == null || wav.length <= 44) {
      report('没有录到声音——点按麦克风后再开口');
      return;
    }
    report('PC 引擎识别中…', error: false);
    try {
      final text = (await stt_(wav)).trim();
      if (text.isEmpty) {
        report('没有听清——请靠近一点、放慢语速再试');
        return;
      }
      target
        ..text = text
        ..selection = TextSelection.collapsed(offset: text.length);
    } catch (e) {
      report('PC 引擎识别失败：${_readableSttError(e)}');
    }
  }

  /// #18 项 1：dsh_client 抛的是 DshRpcException——剥掉类名前缀只留人话
  /// （例：「PC 引擎没有语音识别面（speech/catalog 404）——安装…」）。
  static String _readableSttError(Object e) {
    final s = e.toString();
    final m = RegExp(r'DshRpcException\([^)]*\):\s*(.+)$').firstMatch(s);
    return m?.group(1) ?? s;
  }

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

/// initialize 失败分类（voice_input_test 锚点）。
enum SkInitFailure {
  /// 设备无 RecognitionService 引擎（国产 ROM 常态）。
  noRecognizer,

  /// 权限被拒。
  permission,

  /// 插件上下文丢失。
  missingContext,

  /// 其他。
  unknown,
}
