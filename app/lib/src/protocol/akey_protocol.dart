// AKey BLE プロトコル v1（docs/protocol.md）のエンコード・デコード。
// ここは Flutter に依存しない純粋な Dart にしておき、テストしやすくする。

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

class AKeyUuids {
  static const service = '6a4b0001-8c2e-4f1d-9b7a-3e5d2c1f0a00';
  static const button = '6a4b0002-8c2e-4f1d-9b7a-3e5d2c1f0a00';
  static const led = '6a4b0003-8c2e-4f1d-9b7a-3e5d2c1f0a00';
  static const info = '6a4b0004-8c2e-4f1d-9b7a-3e5d2c1f0a00';
  static const config = '6a4b0005-8c2e-4f1d-9b7a-3e5d2c1f0a00';
  static const display = '6a4b0006-8c2e-4f1d-9b7a-3e5d2c1f0a00';
}

const int kProtocolVersion = 1;

// ---------------------------------------------------------------------------
// ボタンイベント
// ---------------------------------------------------------------------------

enum ButtonEventType {
  press(0x01, 'press', '押下'),
  release(0x02, 'release', '解放'),
  click(0x10, 'click', 'クリック'),
  doubleClick(0x11, 'double_click', 'ダブルクリック'),
  longPress(0x12, 'long_press', '長押し');

  const ButtonEventType(this.code, this.wireName, this.label);

  final int code;
  final String wireName;
  final String label;

  /// クリック・ダブルクリック・長押し（アクションを割り当てられるもの）
  bool get isGesture => code >= 0x10;

  static const gestures = [click, doubleClick, longPress];

  static ButtonEventType? fromCode(int code) {
    for (final t in values) {
      if (t.code == code) return t;
    }
    return null;
  }

  static ButtonEventType? fromWireName(String name) {
    for (final t in values) {
      if (t.wireName == name) return t;
    }
    return null;
  }
}

class ButtonEvent {
  ButtonEvent({
    required this.type,
    required this.seq,
    this.durationMs = 0,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  final ButtonEventType type;
  final int seq;
  final int durationMs;
  final DateTime timestamp;

  static ButtonEvent? decode(List<int> bytes) {
    if (bytes.length < 2) return null;
    final type = ButtonEventType.fromCode(bytes[0]);
    if (type == null) return null;
    final duration = bytes.length >= 4 ? bytes[2] | (bytes[3] << 8) : 0;
    return ButtonEvent(type: type, seq: bytes[1], durationMs: duration);
  }

  Uint8List encode() => Uint8List.fromList([
        type.code,
        seq & 0xFF,
        durationMs & 0xFF,
        (durationMs >> 8) & 0xFF,
      ]);

  @override
  String toString() => 'ButtonEvent(${type.wireName}, seq=$seq, ${durationMs}ms)';
}

// ---------------------------------------------------------------------------
// LED
// ---------------------------------------------------------------------------

enum LedMode {
  off(0, 'off', '消灯'),
  solid(1, 'solid', '点灯'),
  blink(2, 'blink', '点滅'),
  breathe(3, 'breathe', '呼吸');

  const LedMode(this.code, this.wireName, this.label);

  final int code;
  final String wireName;
  final String label;

  static LedMode fromCode(int code) =>
      values.firstWhere((m) => m.code == code, orElse: () => off);

  static LedMode? fromWireName(String name) {
    for (final m in values) {
      if (m.wireName == name) return m;
    }
    return null;
  }
}

class LedState {
  const LedState({
    this.mode = LedMode.off,
    this.r = 0,
    this.g = 0,
    this.b = 0,
    this.periodMs = 1000,
    this.repeat = 0,
    this.clearOnPress = false,
    this.source = 'app',
  });

  static const LedState off = LedState();

  final LedMode mode;
  final int r;
  final int g;
  final int b;
  final int periodMs;
  final int repeat;

  /// 次にキーが押されたら消灯する（通知の確認用）。デバイスには送らない。
  final bool clearOnPress;

  /// 設定した主体（API クライアント名など）。デバイスには送らない。
  final String source;

  bool get isOff => mode == LedMode.off;

  /// 単色 LED での明るさ（ファームウェアと同じく R・G・B の最大値）
  int get brightness => [r, g, b].reduce((a, c) => a > c ? a : c);

  String get colorHex =>
      '#${[r, g, b].map((v) => v.toRadixString(16).padLeft(2, '0')).join()}';

  /// 点滅・呼吸で繰り返し回数が決まっている場合、終了までの時間
  Duration? get finiteDuration {
    if (repeat == 0) return null;
    if (mode != LedMode.blink && mode != LedMode.breathe) return null;
    return Duration(milliseconds: periodMs * repeat);
  }

  Uint8List encode() => Uint8List.fromList([
        mode.code,
        r,
        g,
        b,
        periodMs & 0xFF,
        (periodMs >> 8) & 0xFF,
        repeat,
      ]);

  static LedState decode(List<int> bytes) {
    if (bytes.length < 4) return LedState.off;
    return LedState(
      mode: LedMode.fromCode(bytes[0]),
      r: bytes[1],
      g: bytes[2],
      b: bytes[3],
      periodMs: bytes.length >= 6 ? bytes[4] | (bytes[5] << 8) : 1000,
      repeat: bytes.length >= 7 ? bytes[6] : 0,
      source: 'device',
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode.wireName,
        'color': colorHex,
        'periodMs': periodMs,
        'repeat': repeat,
        'clearOnPress': clearOnPress,
        'source': source,
      };

  /// API から受け取った JSON を検証して LedState にする。不正な値は FormatException。
  factory LedState.fromJson(Map<String, dynamic> json, {String defaultSource = 'api'}) {
    final modeName = json['mode'];
    if (modeName is! String) {
      throw const FormatException('"mode" は必須です（off / solid / blink / breathe）');
    }
    final mode = LedMode.fromWireName(modeName);
    if (mode == null) {
      throw FormatException('不明な mode: $modeName');
    }

    var rgb = const [255, 255, 255];
    final color = json['color'];
    if (color != null) {
      if (color is! String) throw const FormatException('"color" は "#rrggbb" 形式の文字列です');
      rgb = parseHexColor(color);
    }
    if (mode == LedMode.off) rgb = const [0, 0, 0];

    final period = _intField(json, 'periodMs', 1000);
    if (period < 100 || period > 10000) {
      throw const FormatException('"periodMs" は 100〜10000 の範囲です');
    }
    final repeat = _intField(json, 'repeat', 0);
    if (repeat < 0 || repeat > 255) {
      throw const FormatException('"repeat" は 0〜255 の範囲です');
    }
    final clear = json['clearOnPress'] ?? false;
    if (clear is! bool) throw const FormatException('"clearOnPress" は true / false です');
    final source = json['source'] ?? defaultSource;
    if (source is! String) throw const FormatException('"source" は文字列です');

    return LedState(
      mode: mode,
      r: rgb[0],
      g: rgb[1],
      b: rgb[2],
      periodMs: period,
      repeat: repeat,
      clearOnPress: mode == LedMode.off ? false : clear,
      source: source.length > 64 ? source.substring(0, 64) : source,
    );
  }

  LedState copyWith({
    LedMode? mode,
    int? r,
    int? g,
    int? b,
    int? periodMs,
    int? repeat,
    bool? clearOnPress,
    String? source,
  }) =>
      LedState(
        mode: mode ?? this.mode,
        r: r ?? this.r,
        g: g ?? this.g,
        b: b ?? this.b,
        periodMs: periodMs ?? this.periodMs,
        repeat: repeat ?? this.repeat,
        clearOnPress: clearOnPress ?? this.clearOnPress,
        source: source ?? this.source,
      );

  /// 時刻 [elapsedMs] における明るさ（0.0〜1.0）。ファームウェアと同じ計算。
  double levelAt(int elapsedMs) {
    final period = periodMs == 0 ? 1000 : periodMs;
    final done = finiteDuration;
    if (done != null && elapsedMs >= done.inMilliseconds) return 0;
    switch (mode) {
      case LedMode.off:
        return 0;
      case LedMode.solid:
        return 1;
      case LedMode.blink:
        return (elapsedMs % period) < period / 2 ? 1 : 0;
      case LedMode.breathe:
        final phase = (elapsedMs % period) / period;
        return (1 - math.cos(phase * 2 * math.pi)) / 2;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LedState &&
      other.mode == mode &&
      other.r == r &&
      other.g == g &&
      other.b == b &&
      other.periodMs == periodMs &&
      other.repeat == repeat &&
      other.clearOnPress == clearOnPress &&
      other.source == source;

  @override
  int get hashCode => Object.hash(mode, r, g, b, periodMs, repeat, clearOnPress, source);

  @override
  String toString() => 'LedState(${mode.wireName} $colorHex ${periodMs}ms x$repeat)';
}

int _intField(Map<String, dynamic> json, String key, int fallback) {
  final v = json[key];
  if (v == null) return fallback;
  if (v is int) return v;
  if (v is double && v == v.roundToDouble()) return v.toInt();
  throw FormatException('"$key" は整数です');
}

/// "#rrggbb" / "rrggbb" / "#rgb" を [r, g, b] にする。
List<int> parseHexColor(String input) {
  var s = input.trim();
  if (s.startsWith('#')) s = s.substring(1);
  if (s.length == 3) s = s.split('').map((c) => '$c$c').join();
  if (s.length != 6 || !RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(s)) {
    throw FormatException('色は "#rrggbb" 形式で指定してください: $input');
  }
  return [
    int.parse(s.substring(0, 2), radix: 16),
    int.parse(s.substring(2, 4), radix: 16),
    int.parse(s.substring(4, 6), radix: 16),
  ];
}

// ---------------------------------------------------------------------------
// デバイス情報・設定
// ---------------------------------------------------------------------------

class DeviceInfo {
  const DeviceInfo({
    required this.name,
    required this.id,
    this.proto = kProtocolVersion,
    this.firmware = 'unknown',
    this.board = 'unknown',
    this.ledType = 'rgb',
    this.display,
  });

  final String name;
  final String id;
  final int proto;
  final String firmware;
  final String board;
  final String ledType;

  /// 単色 LED（色は変えられず、明るさだけ反映される）
  bool get isMono => ledType == 'mono';

  /// 画面の解像度（"128x128" など）。画面が無いボードは null
  final String? display;

  bool get hasDisplay => display != null;

  static DeviceInfo parse(List<int> bytes, {required String name, required String fallbackId}) {
    try {
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      return DeviceInfo(
        name: name,
        id: (json['id'] as String?) ?? fallbackId,
        proto: (json['proto'] as num?)?.toInt() ?? kProtocolVersion,
        firmware: (json['fw'] as String?) ?? 'unknown',
        board: (json['board'] as String?) ?? 'unknown',
        ledType: (json['led'] as String?) ?? 'rgb',
        display: json['display'] as String?,
      );
    } catch (_) {
      return DeviceInfo(name: name, id: fallbackId);
    }
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'id': id,
        'proto': proto,
        'fw': firmware,
        'board': board,
        'led': ledType,
        if (display != null) 'display': display,
      };
}

class DeviceConfig {
  const DeviceConfig({
    this.doubleClickMs = 250,
    this.longPressMs = 600,
    this.brightness = 80,
    this.statusIndicator = true,
  });

  final int doubleClickMs;
  final int longPressMs;
  final int brightness;
  final bool statusIndicator;

  Uint8List encode() => Uint8List.fromList([
        doubleClickMs & 0xFF,
        (doubleClickMs >> 8) & 0xFF,
        longPressMs & 0xFF,
        (longPressMs >> 8) & 0xFF,
        brightness & 0xFF,
        statusIndicator ? 0x01 : 0x00,
      ]);

  static DeviceConfig? decode(List<int> bytes) {
    if (bytes.length < 6) return null;
    return DeviceConfig(
      doubleClickMs: bytes[0] | (bytes[1] << 8),
      longPressMs: bytes[2] | (bytes[3] << 8),
      brightness: bytes[4],
      statusIndicator: (bytes[5] & 0x01) != 0,
    );
  }

  DeviceConfig copyWith({int? doubleClickMs, int? longPressMs, int? brightness, bool? statusIndicator}) =>
      DeviceConfig(
        doubleClickMs: doubleClickMs ?? this.doubleClickMs,
        longPressMs: longPressMs ?? this.longPressMs,
        brightness: brightness ?? this.brightness,
        statusIndicator: statusIndicator ?? this.statusIndicator,
      );
}

/// 画面に出せるアイコン（番号はファームウェアと共通）
enum DisplayIcon {
  check('check', 'チェック'),
  cross('cross', 'バツ'),
  alert('alert', '注意'),
  play('play', '再生'),
  pause('pause', '一時停止'),
  stop('stop', '停止'),
  mic('mic', 'マイク'),
  micOff('mic_off', 'ミュート'),
  bell('bell', 'ベル'),
  heart('heart', 'ハート'),
  star('star', 'スター');

  const DisplayIcon(this.id, this.label);
  final String id;
  final String label;

  static DisplayIcon? fromId(String? id) {
    for (final i in values) {
      if (i.id == id) return i;
    }
    return null;
  }
}

/// 画面に出す内容（Display Characteristic）。
///   文字 … text
///   アイコン … icon（text は下に出す小さなラベル）
///   タイマー … timerSeconds 秒のカウントダウンをデバイス側で表示（text はラベル）
/// どれも指定が無ければステータス画面に戻す。
class DisplayContent {
  const DisplayContent({
    this.text = '',
    this.fg = '#ffffff',
    this.bg = '#000000',
    this.size = 0,
    this.icon,
    this.timerSeconds = 0,
    this.timerEndsAt,
    this.source = 'app',
  });

  static const maxBytes = 200;
  static const maxLabelBytes = 60;
  static const maxTimerSeconds = 99 * 60 + 59;
  static const clear = DisplayContent();

  final String text;
  final String fg;
  final String bg;

  /// 0 = 自動、1〜3 = 倍率（文字のときだけ）
  final int size;
  final DisplayIcon? icon;

  /// タイマーの長さ（秒）。0 ならタイマーではない
  final int timerSeconds;

  /// タイマーが終わる時刻。再接続して送り直すときに残り時間を出すのに使う
  final DateTime? timerEndsAt;
  final String source;

  bool get isTimer => timerSeconds > 0;
  bool get isIcon => !isTimer && icon != null;
  bool get isClear => !isTimer && icon == null && text.isEmpty;

  /// 今の残り秒数（タイマーのとき）
  int remainingSeconds([DateTime? now]) {
    if (!isTimer) return 0;
    final end = timerEndsAt;
    if (end == null) return timerSeconds;
    final ms = end.difference(now ?? DateTime.now()).inMilliseconds;
    return ms <= 0 ? 0 : ((ms + 999) ~/ 1000).clamp(0, timerSeconds);
  }

  factory DisplayContent.fromJson(Map<String, dynamic> json, {String defaultSource = 'api'}) {
    final text = json['text'];
    if (text != null && text is! String) throw const FormatException('"text" は文字列で指定してください');
    final t = (text as String?) ?? '';
    String color(String key, String fallback) {
      final v = json[key];
      if (v == null) return fallback;
      if (v is! String) throw FormatException('"$key" は "#rrggbb" で指定してください');
      final rgb = parseHexColor(v);
      return '#${rgb.map((c) => c.toRadixString(16).padLeft(2, '0')).join()}';
    }

    final size = (json['size'] as num?)?.toInt() ?? 0;
    if (size < 0 || size > 3) throw const FormatException('"size" は 0（自動）〜3 です');

    final iconRaw = json['icon'];
    DisplayIcon? icon;
    if (iconRaw != null) {
      icon = iconRaw is String ? DisplayIcon.fromId(iconRaw) : null;
      if (icon == null) {
        throw FormatException('"icon" は ${DisplayIcon.values.map((i) => i.id).join(' / ')} のどれかです');
      }
    }
    final timerRaw = json['timer'];
    var timer = 0;
    if (timerRaw != null) {
      if (timerRaw is! num || timerRaw < 1 || timerRaw > maxTimerSeconds) {
        throw const FormatException('"timer" は 1〜5999 秒で指定してください');
      }
      timer = timerRaw.toInt();
    }
    final limit = (icon != null || timer > 0) ? maxLabelBytes : maxBytes;
    if (utf8.encode(t).length > limit) throw FormatException('"text" は UTF-8 で $limit バイトまでです');
    return DisplayContent(
      text: t,
      fg: color('fg', '#ffffff'),
      bg: color('bg', '#000000'),
      size: size,
      icon: icon,
      timerSeconds: timer,
      timerEndsAt: timer > 0 ? DateTime.now().add(Duration(seconds: timer)) : null,
      source: (json['source'] as String?) ?? defaultSource,
    );
  }

  Map<String, dynamic> toJson() => {
        'text': text,
        'fg': fg,
        'bg': bg,
        'size': size,
        if (icon != null) 'icon': icon!.id,
        if (isTimer) 'timer': timerSeconds,
        if (isTimer) 'remaining': remainingSeconds(),
        'source': source,
      };

  /// 文字:     [0]=1 [1..3] 文字色 [4..6] 背景色 [7] サイズ [8..] UTF-8
  /// アイコン: [0]=2 [1..3] 色 [4..6] 背景色 [7] アイコン番号 [8..] ラベル
  /// タイマー: [0]=3 [1..3] 色 [4..6] 背景色 [7..8] 残り秒 (u16 LE) [9..] ラベル
  /// 消すときは長さ 0
  Uint8List encode([DateTime? now]) {
    if (isClear) return Uint8List(0);
    final colors = [...parseHexColor(fg), ...parseHexColor(bg)];
    if (isTimer) {
      final s = remainingSeconds(now);
      return Uint8List.fromList([3, ...colors, s & 0xff, s >> 8, ...utf8.encode(text).take(maxLabelBytes)]);
    }
    if (icon != null) {
      return Uint8List.fromList([2, ...colors, icon!.index, ...utf8.encode(text).take(maxLabelBytes)]);
    }
    return Uint8List.fromList([1, ...colors, size, ...utf8.encode(text).take(maxBytes)]);
  }

  DisplayContent copyWith({String? source}) => DisplayContent(
        text: text,
        fg: fg,
        bg: bg,
        size: size,
        icon: icon,
        timerSeconds: timerSeconds,
        timerEndsAt: timerEndsAt,
        source: source ?? this.source,
      );
}
