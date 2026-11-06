// Platform Adapter: OS 固有の操作を抽象化する。
// 新しい OS に対応するときは、このクラスを実装して create() に追加する。

import 'dart:io';

import 'package:flutter/services.dart';

import '../core/settings.dart';
import 'key_combo.dart';

abstract class PlatformAdapter {
  String get osName;

  /// この OS で実行できるアクション
  Set<ActionType> get supportedActions;

  Future<void> launchApp(String app);

  Future<void> openUrl(String url);

  Future<void> mediaPlayPause(String player);

  /// キーの組み合わせを押す（"cmd+c" など。書式は [KeyCombo.parse]）
  Future<void> pressKeys(String combo);

  /// 文字列をキーボード入力する
  Future<void> typeText(String text);

  /// 今のマウスカーソルの位置でクリックする
  Future<void> mouseClick(MouseClick click);

  /// 音量を変える・ミュートする
  Future<void> setVolume(VolumeOp op);

  /// キー入力・クリックに必要な許可があるか。prompt: true で OS の許可ダイアログを出す
  Future<bool> inputAllowed({bool prompt = false});

  /// 許可を設定する画面を開く
  Future<void> openInputSettings();

  /// アプリ選択の候補
  Future<List<String>> listApplications();

  /// 一番手前にあるアプリの名前（わからなければ空文字）
  Future<String> frontmostApp();

  static PlatformAdapter create() {
    if (Platform.isMacOS) return MacOSPlatformAdapter();
    return UnsupportedPlatformAdapter();
  }
}

class ActionFailure implements Exception {
  ActionFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// URL として開いてよいか。file: や javascript: などは拒否する。
Uri validateUrl(String input) {
  final uri = Uri.tryParse(input.trim());
  const allowed = {'http', 'https', 'mailto'};
  if (uri == null || !allowed.contains(uri.scheme.toLowerCase())) {
    throw ActionFailure('http / https / mailto の URL を指定してください');
  }
  if ((uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isEmpty) {
    throw ActionFailure('URL のホスト名がありません');
  }
  return uri;
}

class MacOSPlatformAdapter implements PlatformAdapter {
  @override
  String get osName => 'macOS';

  @override
  Set<ActionType> get supportedActions => ActionType.values.toSet();

  @override
  Future<void> launchApp(String app) async {
    final name = app.trim();
    if (name.isEmpty) throw ActionFailure('アプリが指定されていません');
    final args = name.endsWith('.app') && name.contains('/') ? [name] : ['-a', name];
    await _run('/usr/bin/open', args);
  }

  @override
  Future<void> openUrl(String url) async {
    final uri = validateUrl(url);
    await _run('/usr/bin/open', [uri.toString()]);
  }

  @override
  Future<void> mediaPlayPause(String player) async {
    final target = switch (player.trim()) {
      'Spotify' => 'Spotify',
      _ => 'Music',
    };
    await _run('/usr/bin/osascript', ['-e', 'tell application "$target" to playpause']);
  }

  @override
  Future<void> setVolume(VolumeOp op) async {
    const cur = 'output volume of (get volume settings)';
    final script = switch (op.kind) {
      'up' => 'set volume output volume (($cur) + 10)',
      'down' => 'set volume output volume (($cur) - 10)',
      'mute' => 'set volume output muted true',
      'unmute' => 'set volume output muted false',
      'toggleMute' => 'set volume output muted (not (output muted of (get volume settings)))',
      _ => 'set volume output volume ${op.level}',
    };
    await _run('/usr/bin/osascript', ['-e', script]);
  }

  static const _input = MethodChannel('akey/input');

  @override
  Future<void> pressKeys(String combo) => _invoke('key', KeyCombo.parse(combo).toChannelArgs());

  @override
  Future<void> typeText(String text) async {
    if (text.isEmpty) throw ActionFailure('入力する文字が指定されていません');
    await _invoke('type', {'text': text});
  }

  @override
  Future<void> mouseClick(MouseClick click) => _invoke('click', {'button': click.id});

  @override
  Future<bool> inputAllowed({bool prompt = false}) async =>
      await _input.invokeMethod<bool>('isTrusted', {'prompt': prompt}) ?? false;

  @override
  Future<void> openInputSettings() => _input.invokeMethod('openSettings');

  /// 許可ダイアログは起動ごとに 1 回だけ出す（ブロックが動くたびに出さない）
  bool _promptedOnce = false;

  Future<void> _invoke(String method, Map<String, Object> args) async {
    try {
      await _input.invokeMethod(method, args);
    } on PlatformException catch (e) {
      if (e.code == 'not_trusted') {
        if (!_promptedOnce) {
          _promptedOnce = true;
          // 一覧にアプリを載せるため、許可ダイアログも出しておく
          await inputAllowed(prompt: true);
        }
        throw ActionFailure('キー入力・クリックには許可が必要です。システム設定 → プライバシーとセキュリティ → '
            'アクセシビリティ で AKey をオンにしてください（オンにしたらアプリを起動し直す）');
      }
      throw ActionFailure(e.message ?? e.code);
    }
  }

  @override
  Future<List<String>> listApplications() async {
    final names = <String>{};
    for (final dir in ['/Applications', '/System/Applications', '/System/Applications/Utilities',
      '${Platform.environment['HOME']}/Applications']) {
      final d = Directory(dir);
      if (!await d.exists()) continue;
      try {
        await for (final e in d.list(followLinks: false)) {
          final base = e.path.split('/').last;
          if (base.endsWith('.app')) names.add(base.substring(0, base.length - 4));
        }
      } catch (_) {}
    }
    final list = names.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  @override
  Future<String> frontmostApp() async {
    // lsappinfo は許可なしで使える（System Events だと「オートメーション」の許可が要る）
    try {
      final front = await Process.run('/usr/bin/lsappinfo', ['front']);
      final asn = (front.stdout as String).trim();
      if (front.exitCode != 0 || asn.isEmpty) return '';
      final info = await Process.run('/usr/bin/lsappinfo', ['info', '-only', 'name', asn]);
      final m = RegExp(r'^"(.*)"\s+ASN', multiLine: true).firstMatch(info.stdout as String);
      return m?.group(1) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> _run(String exe, List<String> args) async {
    final result = await Process.run(exe, args);
    if (result.exitCode != 0) {
      final err = (result.stderr as String).trim();
      throw ActionFailure(err.isEmpty ? '$exe が終了コード ${result.exitCode} で失敗しました' : err);
    }
  }
}

class UnsupportedPlatformAdapter implements PlatformAdapter {
  @override
  String get osName => Platform.operatingSystem;

  @override
  Set<ActionType> get supportedActions => {
        ActionType.none,
        ActionType.wait,
        ActionType.toggle,
        ActionType.httpRequest,
        ActionType.led,
        ActionType.display,
        ActionType.displayIcon,
        ActionType.timer,
      };

  @override
  Future<void> launchApp(String app) async => throw ActionFailure('この OS ではアプリ起動に未対応です');

  @override
  Future<void> openUrl(String url) async => throw ActionFailure('この OS では URL を開く操作に未対応です');

  @override
  Future<void> mediaPlayPause(String player) async => throw ActionFailure('この OS ではメディア操作に未対応です');

  @override
  Future<void> pressKeys(String combo) async => throw ActionFailure('この OS ではキー入力に未対応です');

  @override
  Future<void> typeText(String text) async => throw ActionFailure('この OS では文字入力に未対応です');

  @override
  Future<void> mouseClick(MouseClick click) async => throw ActionFailure('この OS ではクリックに未対応です');

  @override
  Future<void> setVolume(VolumeOp op) async => throw ActionFailure('この OS では音量の操作に未対応です');

  @override
  Future<bool> inputAllowed({bool prompt = false}) async => false;

  @override
  Future<void> openInputSettings() async {}

  @override
  Future<List<String>> listApplications() async => const [];

  @override
  Future<String> frontmostApp() async => '';
}
