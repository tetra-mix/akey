// Settings Manager: 設定を JSON ファイルに保存・読み込みする。
//   ~/Library/Application Support/akey/settings.json   … アプリ設定
//   ~/.akey/api.json                                   … 外部プログラム向けの接続情報（600）

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../program/program.dart';
import '../protocol/akey_protocol.dart';

enum ActionType {
  none('none', '何もしない'),
  launchApp('launchApp', 'アプリを開く'),
  openUrl('openUrl', 'URL を開く'),
  mediaPlayPause('mediaPlayPause', '音楽の再生 / 一時停止'),
  keystroke('keystroke', 'キーを押す'),
  typeText('typeText', '文字を入力する'),
  mouseClick('mouseClick', 'マウスをクリック'),
  volume('volume', '音量・ミュート'),
  httpRequest('httpRequest', 'HTTP リクエスト'),
  wait('wait', '待つ'),
  toggle('toggle', '交互に切り替え'),
  led('led', 'LED を光らせる'),
  display('display', '画面に表示'),
  displayIcon('displayIcon', '画面にアイコン'),
  timer('timer', 'タイマー'),
  shortcut('shortcut', 'ショートカットを実行'),
  notify('notify', '通知を出す'),
  say('say', '読み上げる'),
  sound('sound', 'サウンドを鳴らす'),
  clipboard('clipboard', 'クリップボードにコピー'),
  lockScreen('lockScreen', '画面をロック');

  const ActionType(this.id, this.label);
  final String id;
  final String label;

  static ActionType fromId(String? id) =>
      values.firstWhere((t) => t.id == id, orElse: () => none);
}

enum MouseClick {
  left('left', '左クリック'),
  right('right', '右クリック'),
  double('double', 'ダブルクリック');

  const MouseClick(this.id, this.label);
  final String id;
  final String label;

  static MouseClick fromId(String? id) => values.firstWhere((c) => c.id == id, orElse: () => left);
}

class ActionConfig {
  const ActionConfig({this.type = ActionType.none, this.value = ''});

  final ActionType type;

  /// launchApp: アプリ名または .app のパス / openUrl: URL / mediaPlayPause: 対象アプリ（Music / Spotify）
  /// keystroke: キーの組み合わせ（"cmd+c" など） / typeText: 入力する文字列
  /// mouseClick: left / right / double（今のカーソル位置をクリック）
  /// display: 表示する文字（空でステータス画面に戻す）/ wait: ミリ秒 / led: "モード:#rrggbb"（例: "blink:#00ff00"。モードは solid / blink / breathe / off）
  /// volume: up / down / mute / unmute / toggleMute / set:0〜100
  /// httpRequest: JSON {"method","url","body"} / toggle: なし（区切り。上下を交互に実行）
  /// displayIcon: JSON {"icon","color","label"} / timer: JSON {"seconds","label"}
  final String value;

  Map<String, dynamic> toJson() => {'type': type.id, 'value': value};

  factory ActionConfig.fromJson(Object? json) {
    if (json is! Map) return const ActionConfig();
    return ActionConfig(
      type: ActionType.fromId(json['type'] as String?),
      value: (json['value'] as String?) ?? '',
    );
  }

  String describe() => switch (type) {
        ActionType.none => '何もしない',
        ActionType.launchApp => '「$value」を開く',
        ActionType.openUrl => '$value を開く',
        ActionType.mediaPlayPause => '${value.isEmpty ? 'Music' : value} を再生 / 一時停止',
        ActionType.keystroke => '$value を押す',
        ActionType.typeText => '「$value」を入力',
        ActionType.mouseClick => MouseClick.fromId(value).label,
        ActionType.display => value.isEmpty ? '画面をステータス表示に戻す' : '画面に「$value」',
        ActionType.wait => '${waitMs(value) / 1000} 秒待つ',
        ActionType.volume => VolumeOp.parse(value).label,
        ActionType.httpRequest => () {
            final r = HttpRequestSpec.parse(value);
            return '${r.method} ${r.url}';
          }(),
        ActionType.toggle => '交互に切り替え',
        ActionType.displayIcon => () {
            final c = displayIconOf(value);
            return '画面に${c.icon?.label ?? 'アイコン'}${c.text.isEmpty ? '' : '「${c.text}」'}';
          }(),
        ActionType.timer => () {
            final c = timerOf(value);
            return '${formatDuration(c.timerSeconds)} のタイマー${c.text.isEmpty ? '' : '「${c.text}」'}';
          }(),
        ActionType.led => () {
            final s = ledStateOf(value);
            return s.isOff ? 'LED を消す' : 'LED を${s.mode.label}（${s.colorHex}）';
          }(),
        ActionType.shortcut => 'ショートカット「$value」を実行',
        ActionType.notify => '通知「${NotifySpec.parse(value).body}」',
        ActionType.say => '「$value」と話す',
        ActionType.sound => 'サウンド $value',
        ActionType.clipboard => 'クリップボードにコピー',
        ActionType.lockScreen => '画面をロック',
      };
}

/// wait ブロックの待ち時間（0〜60 秒）
int waitMs(String value) => (int.tryParse(value.trim()) ?? 500).clamp(0, 60000);

/// led ブロックの値 → LED 状態
LedState ledStateOf(String value) {
  // "モード:#rrggbb" に、次の押下で消すときは ":clear" が付く
  final parts = value.split(':');
  final mode = parts[0];
  final color = parts.length > 1 ? parts[1] : '#ffffff';
  final clear = parts.length > 2 && parts[2] == 'clear';
  try {
    return LedState.fromJson(
      {'mode': mode.isEmpty ? 'solid' : mode, 'color': color, 'clearOnPress': clear},
      defaultSource: 'recipe',
    );
  } catch (_) {
    return LedState.fromJson({'mode': 'solid', 'color': '#ffffff', 'clearOnPress': clear}, defaultSource: 'recipe');
  }
}

String ledValueOf(LedState s) => '${s.mode.wireName}:${s.colorHex}${s.clearOnPress ? ':clear' : ''}';

/// volume ブロックの値
class VolumeOp {
  const VolumeOp(this.kind, [this.level = 50]);

  /// up / down / mute / unmute / toggleMute / set
  final String kind;
  final int level;

  static const kinds = ['up', 'down', 'toggleMute', 'mute', 'unmute', 'set'];

  static VolumeOp parse(String value) {
    final v = value.trim();
    if (v.startsWith('set:')) return VolumeOp('set', (int.tryParse(v.substring(4)) ?? 50).clamp(0, 100));
    return VolumeOp(kinds.contains(v) ? v : 'up');
  }

  String get value => kind == 'set' ? 'set:$level' : kind;

  String get label => switch (kind) {
        'up' => '音量を上げる',
        'down' => '音量を下げる',
        'mute' => 'ミュートする',
        'unmute' => 'ミュートを解除',
        'toggleMute' => 'ミュートを切り替え',
        _ => '音量を $level% にする',
      };
}

/// httpRequest ブロックの値
/// notify アクションの値（JSON で title と body を持つ）
class NotifySpec {
  const NotifySpec({this.title = '', this.body = ''});

  final String title;
  final String body;

  static NotifySpec parse(String value) {
    final j = _jsonMap(value);
    return NotifySpec(title: j['title'] as String? ?? '', body: j['body'] as String? ?? '');
  }

  String get value => jsonEncode({'title': title, 'body': body});
}

class HttpRequestSpec {
  const HttpRequestSpec({this.method = 'POST', this.url = 'https://', this.body = ''});

  final String method;
  final String url;
  final String body;

  static const methods = ['GET', 'POST', 'PUT', 'DELETE'];

  static HttpRequestSpec parse(String value) {
    final j = _jsonMap(value);
    final m = (j['method'] as String? ?? 'POST').toUpperCase();
    return HttpRequestSpec(
      method: methods.contains(m) ? m : 'POST',
      url: j['url'] as String? ?? '',
      body: j['body'] as String? ?? '',
    );
  }

  String get value => jsonEncode({'method': method, 'url': url, 'body': body});

  HttpRequestSpec copyWith({String? method, String? url, String? body}) =>
      HttpRequestSpec(method: method ?? this.method, url: url ?? this.url, body: body ?? this.body);
}

Map<String, dynamic> _jsonMap(String value) {
  try {
    final j = jsonDecode(value);
    if (j is Map<String, dynamic>) return j;
  } catch (_) {}
  return const {};
}

/// displayIcon ブロックの値 → 画面の内容
DisplayContent displayIconOf(String value) {
  final j = _jsonMap(value);
  return DisplayContent(
    icon: DisplayIcon.fromId(j['icon'] as String?) ?? DisplayIcon.check,
    fg: _hexOr(j['color'], '#00e676'),
    text: _clip(j['label'] as String? ?? '', DisplayContent.maxLabelBytes),
    source: 'recipe',
  );
}

String displayIconValue({required DisplayIcon icon, required String color, required String label}) =>
    jsonEncode({'icon': icon.id, 'color': color, 'label': label});

/// timer ブロックの値 → 画面の内容（終了時刻は実行した時点から）
DisplayContent timerOf(String value, {DateTime? start}) {
  final j = _jsonMap(value);
  final sec = ((j['seconds'] as num?)?.toInt() ?? 300).clamp(1, DisplayContent.maxTimerSeconds);
  return DisplayContent(
    timerSeconds: sec,
    timerEndsAt: (start ?? DateTime.now()).add(Duration(seconds: sec)),
    fg: _hexOr(j['color'], '#ff9100'),
    text: _clip(j['label'] as String? ?? '', DisplayContent.maxLabelBytes),
    source: 'recipe',
  );
}

String timerValue({required int seconds, required String label, String color = '#ff9100'}) =>
    jsonEncode({'seconds': seconds, 'label': label, 'color': color});

String formatDuration(int seconds) {
  final m = seconds ~/ 60, s = seconds % 60;
  return m == 0 ? '$s 秒' : (s == 0 ? '$m 分' : '$m 分 $s 秒');
}

String _hexOr(Object? v, String fallback) {
  if (v is! String) return fallback;
  try {
    parseHexColor(v);
    return v;
  } catch (_) {
    return fallback;
  }
}

String _clip(String s, int maxBytes) {
  while (utf8.encode(s).length > maxBytes) {
    s = String.fromCharCodes(s.runes.toList()..removeLast());
  }
  return s;
}

/// ジェスチャーに割り当てる「レシピ」＝上から順に実行するブロックの並び
typedef Recipe = List<ActionConfig>;

class AppSettings {
  AppSettings({
    required this.program,
    required this.apiToken,
    Map<String, Object?>? variables,
    this.apiPort = defaultApiPort,
    this.lastDeviceId,
    this.lastDeviceName,
    this.autoReconnect = true,
  }) : variables = variables ?? {};

  static const defaultApiPort = 47290;
  static const version = 3;

  /// ブロックで組んだプログラム（Blockly の JSON。lib/src/program/program.dart）
  Map<String, dynamic> program;

  /// 変数の値（名前 → 値）。アプリを再起動しても残す
  final Map<String, Object?> variables;
  String apiToken;
  int apiPort;
  String? lastDeviceId;
  String? lastDeviceName;
  bool autoReconnect;

  factory AppSettings.defaults() => AppSettings(program: defaultProgram(), apiToken: generateToken());

  Map<String, dynamic> toJson() => {
        'version': version,
        'program': program,
        'variables': variables,
        'apiToken': apiToken,
        'apiPort': apiPort,
        'lastDeviceId': lastDeviceId,
        'lastDeviceName': lastDeviceName,
        'autoReconnect': autoReconnect,
      };

  /// version 1 / 2 の設定（ジェスチャーごとのレシピ）は、同じ動きをするブロックに変換して読む
  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final defaults = AppSettings.defaults();
    final Map<String, dynamic> program;
    if (json['program'] is Map<String, dynamic>) {
      program = upgradeProgram(json['program'] as Map<String, dynamic>);
    } else if (json.containsKey('recipes') || json.containsKey('assignments')) {
      program = programFromRecipes(legacyRecipesFromJson(json));
    } else {
      program = defaults.program;
    }
    final vars = json['variables'];
    final token = json['apiToken'];
    return AppSettings(
      program: program,
      variables: vars is Map ? {for (final e in vars.entries) '${e.key}': e.value} : null,
      apiToken: token is String && token.length >= 16 ? token : defaults.apiToken,
      apiPort: (json['apiPort'] as num?)?.toInt() ?? defaultApiPort,
      lastDeviceId: json['lastDeviceId'] as String?,
      lastDeviceName: json['lastDeviceName'] as String?,
      autoReconnect: (json['autoReconnect'] as bool?) ?? true,
    );
  }

  static String generateToken() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(24, (_) => rnd.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }
}

class SettingsStore {
  SettingsStore({String? home}) : _home = home ?? Platform.environment['HOME'] ?? '.';

  final String _home;

  File get settingsFile => File('$_home/Library/Application Support/akey/settings.json');
  File get apiInfoFile => File('$_home/.akey/api.json');

  Future<AppSettings> load() async {
    try {
      if (await settingsFile.exists()) {
        final json = jsonDecode(await settingsFile.readAsString());
        if (json is Map<String, dynamic>) {
          // 形式が変わる前の設定は、念のため別名で残しておく
          final v = (json['version'] as num?)?.toInt() ?? 1;
          if (v < AppSettings.version) {
            await settingsFile.copy('${settingsFile.path}.v$v.bak');
          }
          return AppSettings.fromJson(json);
        }
      }
    } catch (_) {
      // 壊れた設定ファイルは既定値で置き換える
    }
    final s = AppSettings.defaults();
    await save(s);
    return s;
  }

  Future<void> save(AppSettings settings) async {
    await settingsFile.parent.create(recursive: true);
    final tmp = File('${settingsFile.path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(settings.toJson()));
    await tmp.rename(settingsFile.path);
  }

  /// 外部プログラム向けの接続情報を書き出す。トークンを含むので所有者のみ読めるようにする。
  Future<void> writeApiInfo({required int port, required String token}) async {
    final dir = apiInfoFile.parent;
    await dir.create(recursive: true);
    await _chmod('700', dir.path);
    if (!await apiInfoFile.exists()) {
      await apiInfoFile.writeAsString('');
    }
    await _chmod('600', apiInfoFile.path);
    await apiInfoFile.writeAsString(const JsonEncoder.withIndent('  ').convert({
      'url': 'http://127.0.0.1:$port',
      'ws': 'ws://127.0.0.1:$port/v1/events',
      'token': token,
    }));
  }

  static Future<void> _chmod(String mode, String path) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('/bin/chmod', [mode, path]);
    } catch (_) {}
  }
}
