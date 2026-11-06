// ProgramRunner: ブロックで組んだプログラムを実行するインタプリタ。
//
// - 「〜したとき」のブロック（きっかけ）ごとに 1 本のスクリプトとして動く
// - 同じスクリプトが実行中のときに同じきっかけが来たら、後から来た方は無視する
// - 待つ・くり返しのたびに処理を譲るので、「ずっと」でもアプリは固まらない
// - 変数は名前で管理し、値は設定に保存する（ローカル API からも読み書きできる）

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/events.dart';
import '../core/settings.dart';
import '../protocol/akey_protocol.dart';
import 'program.dart';

/// 実行に必要な外部の機能（テストでは差し替える）
abstract class RunnerHost {
  /// 1 つの動作を実行する（失敗したら例外）
  Future<void> runAction(ActionConfig action);

  bool get ledOn;
  bool get connected;

  /// 一番手前のアプリの名前
  Future<String> frontApp();

  /// クリップボードの内容
  Future<String> clipboard();

  /// Mac のバッテリー残量（0〜100）
  Future<num> batteryLevel();

  /// Mac の出力音量（0〜100）
  Future<num> volumeLevel();
}

/// きっかけブロックの種類
const hatTypes = {
  'akey_when_gesture',
  'akey_when_key',
  'akey_when_message',
  'akey_when_connection',
  'akey_when_start',
  'akey_every',
  'akey_when_timer_done',
};

/// macOS の「アクセシビリティ」の許可が要るブロック
const inputBlockTypes = {'akey_keys', 'akey_type', 'akey_click'};

class _StopScript implements Exception {
  const _StopScript();
}

/// 自作ブロック（関数）の「値を返す」
class _Return implements Exception {
  const _Return(this.value);
  final Object? value;
}

class _Thread {
  _Thread(this.hat, this.messageValue);

  final ProgramBlock hat;
  final Object? messageValue;
  bool stopped = false;
  String? current;
  DateTime lastYield = DateTime.now();

  /// 自作ブロックの引数（呼び出しごとに 1 段）
  final scopes = <Map<String, Object?>>[];
}

class ScriptError {
  ScriptError(this.blockId, this.message);
  final String blockId;
  final String message;
}

class ProgramRunner extends ChangeNotifier {
  ProgramRunner({
    required this.bus,
    required this.host,
    required Program Function() program,
    required Map<String, Object?> variables,
    required this.saveVariables,
    bool Function()? buttonsCaptured,
    Random? random,
  })  : _program = program,
        _buttonsCaptured = buttonsCaptured ?? _never,
        _vars = variables,
        _random = random ?? Random();

  final EventBus bus;
  final RunnerHost host;
  final Program Function() _program;
  final Future<void> Function() saveVariables;

  /// 外部プログラム（ゲームなど）がキーを専有している間は、キーのきっかけを動かさない
  final bool Function() _buttonsCaptured;
  static bool _never() => false;
  final Random _random;

  /// 変数の値（名前 → 値）。AppSettings.variables と同じ Map
  final Map<String, Object?> _vars;

  final _threads = <String, _Thread>{};
  final _toggleSecond = <String, bool>{};
  final _everyTimers = <Timer>[];
  String? _everySignature;
  final _errors = <String, ScriptError>{};
  StreamSubscription<AppEvent>? _sub;
  Timer? _timerDone;
  Timer? _saveTimer;
  Timer? _notifyTimer;
  bool _keyDown = false;
  LinkState? _lastLink;

  /// 実行中のスクリプト（きっかけブロックの id）
  Set<String> get runningScripts => _threads.keys.toSet();

  /// 光らせるブロック（実行中のきっかけと、今実行しているブロック）
  Set<String> get activeBlockIds => {
        for (final t in _threads.values) ...[t.hat.id, ?t.current],
      };

  /// 失敗したブロック（block id → エラー）。次にそのスクリプトを実行すると消える
  Map<String, ScriptError> get errors => Map.unmodifiable(_errors);

  Map<String, Object?> get variables => Map.unmodifiable(_vars);

  bool get keyDown => _keyDown;

  void start() {
    _sub = bus.stream.listen(_onEvent);
    programChanged();
  }

  /// プログラムが編集されたら呼ぶ（「〜秒ごと」のタイマーを作り直す）
  void programChanged() {
    final hats = _program().topBlocks.where((b) => b.type == 'akey_every').toList();
    // 編集のたびに数え直さないよう、「〜秒ごと」の組み合わせが変わったときだけ作り直す
    final signature = [for (final h in hats) '${h.id}:${h.fieldText('SECONDS')}'].join(',');
    if (signature == _everySignature) return;
    _everySignature = signature;
    for (final t in _everyTimers) {
      t.cancel();
    }
    _everyTimers.clear();
    for (final hat in hats) {
      final sec = (num.tryParse(hat.fieldText('SECONDS')) ?? 60).clamp(1, 86400);
      final id = hat.id;
      _everyTimers.add(Timer.periodic(Duration(milliseconds: (sec * 1000).round()), (_) {
        final h = _program().findTop(id);
        if (h != null) _startThread(h);
      }));
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    for (final t in _everyTimers) {
      t.cancel();
    }
    stopAll();
    _timerDone?.cancel();
    _saveTimer?.cancel();
    _notifyTimer?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // きっかけ
  // ---------------------------------------------------------------------------

  void _onEvent(AppEvent e) {
    switch (e) {
      case ButtonAppEvent(:final event, :final acknowledged):
        if (event.type == ButtonEventType.press || event.type == ButtonEventType.release) {
          _keyDown = event.type == ButtonEventType.press;
          if (_buttonsCaptured()) return;
          _fire('akey_when_key', (h) => h.fieldText('STATE') == event.type.wireName);
        } else if (!acknowledged && !_buttonsCaptured()) {
          _fire('akey_when_gesture', (h) => h.fieldText('GESTURE') == event.type.wireName);
        }
      case ConnectionAppEvent(:final state):
        final prev = _lastLink;
        _lastLink = state;
        if (state == LinkState.connected && prev != LinkState.connected) {
          _fire('akey_when_connection', (h) => h.fieldText('STATE') == 'connected');
        } else if (prev == LinkState.connected && state != LinkState.connected) {
          _keyDown = false;
          _fire('akey_when_connection', (h) => h.fieldText('STATE') == 'disconnected');
        }
      case MessageAppEvent(:final name, :final value):
        _fire('akey_when_message', (h) => h.fieldText('NAME').trim() == name.trim(), value);
      case DisplayAppEvent(:final content):
        // 画面にタイマーが出たら、終わる時刻に「タイマーが終わったとき」を動かす。途中で画面が変わったら取り消す
        _timerDone?.cancel();
        _timerDone = null;
        final end = content.timerEndsAt;
        if (content.timerSeconds > 0 && end != null) {
          final left = end.difference(DateTime.now());
          _timerDone = Timer(left.isNegative ? Duration.zero : left, () {
            _timerDone = null;
            _fire('akey_when_timer_done', (_) => true);
          });
        }
      default:
        break;
    }
  }

  /// 条件に合うきっかけのスクリプトをすべて始める。始めた数を返す
  int _fire(String type, bool Function(ProgramBlock) match, [Object? value]) {
    var n = 0;
    for (final hat in _program().topBlocks) {
      if (hat.type == type && match(hat) && _startThread(hat, value)) n++;
    }
    return n;
  }

  /// 「▶ 開始したとき」を実行する（アプリ起動時と、画面の ▶ ボタン）
  int runStart() => _fire('akey_when_start', (_) => true);

  /// メッセージを送る（API・「メッセージを送る」ブロック）。受け取ったスクリプトの数を返す
  int sendMessage(String name, Object? value, {String source = 'program'}) {
    bus.publish(MessageAppEvent(name, value, source: source));
    // バスは非同期なので、受け取ったスクリプトの数はここで数える
    return _program()
        .topBlocks
        .where((h) => h.type == 'akey_when_message' && h.fieldText('NAME').trim() == name.trim())
        .length;
  }

  /// きっかけブロックを直接実行する（エディタでクリックしたとき）。
  /// Scratch と同じく、実行中のスクリプトをクリックしたら止める。実行を始めたら true
  bool runScript(String hatId) {
    if (_threads.containsKey(hatId)) {
      stopScript(hatId);
      return false;
    }
    final hat = _program().findTop(hatId);
    if (hat == null || !hatTypes.contains(hat.type)) return false;
    return _startThread(hat);
  }

  void stopScript(String hatId) {
    _threads[hatId]?.stopped = true;
  }

  void stopAll() {
    for (final t in _threads.values) {
      t.stopped = true;
    }
  }

  // ---------------------------------------------------------------------------
  // 実行
  // ---------------------------------------------------------------------------

  bool _startThread(ProgramBlock hat, [Object? messageValue]) {
    if (_threads.containsKey(hat.id)) return false;
    final t = _Thread(hat, messageValue);
    _threads[hat.id] = t;
    _errors.removeWhere((id, _) => hat.descendants.any((b) => b.id == id));
    _changed();
    unawaited(_runThread(t));
    return true;
  }

  Future<void> _runThread(_Thread t) async {
    try {
      await _execChain(t.hat.next, t);
    } on _StopScript {
      // 止める
    } on _Return {
      // 自作ブロックの外の「値を返す」はスクリプトの終わりとして扱う
    } catch (e) {
      final id = t.current ?? t.hat.id;
      _errors[id] = ScriptError(id, '$e');
      bus.publish(ScriptAppEvent(_hatLabel(t.hat), error: '$e'));
    } finally {
      _threads.remove(t.hat.id);
      _changed(immediate: true);
    }
  }

  void _check(_Thread t) {
    if (t.stopped) throw const _StopScript();
  }

  Future<void> _execChain(ProgramBlock? b, _Thread t) async {
    while (b != null) {
      _check(t);
      t.current = b.id;
      _changed();
      await _exec(b, t);
      b = b.next;
    }
  }

  /// くり返しの 1 周ごとに処理を譲る。待たずに回り続けるループでも 20ms に 1 回は休む
  Future<void> _yield(_Thread t) async {
    final now = DateTime.now();
    if (now.difference(t.lastYield).inMilliseconds > 20) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      t.lastYield = DateTime.now();
    } else {
      await Future<void>.delayed(Duration.zero);
    }
    _check(t);
  }

  Future<void> _sleep(int ms, _Thread t) async {
    final end = DateTime.now().add(Duration(milliseconds: ms));
    while (true) {
      _check(t);
      final left = end.difference(DateTime.now()).inMilliseconds;
      if (left <= 0) break;
      await Future<void>.delayed(Duration(milliseconds: min(left, 100)));
    }
    t.lastYield = DateTime.now();
  }

  Future<void> _action(ActionType type, String value) => host.runAction(ActionConfig(type: type, value: value));

  Future<void> _exec(ProgramBlock b, _Thread t) async {
    switch (b.type) {
      // --- アプリ・Web ---
      case 'akey_open_app':
        await _action(ActionType.launchApp, await _text(b, 'APP', t));
      case 'akey_open_url':
        await _action(ActionType.openUrl, await _text(b, 'URL', t));
      case 'akey_media':
        await _action(ActionType.mediaPlayPause, b.fieldText('PLAYER', 'Music'));
      case 'akey_volume':
        await _action(ActionType.volume, VolumeOp.parse(b.fieldText('OP', 'up')).value);
      case 'akey_volume_set':
        final level = toNumber(await _eval(b.input('LEVEL'), t)).round().clamp(0, 100);
        await _action(ActionType.volume, 'set:$level');
      case 'akey_http':
        final spec = HttpRequestSpec(
          method: b.fieldText('METHOD', 'POST'),
          url: await _text(b, 'URL', t),
          body: await _text(b, 'BODY', t),
        );
        await _action(ActionType.httpRequest, spec.value);

      // --- Mac ---
      case 'akey_shortcut':
        await _action(ActionType.shortcut, await _text(b, 'SHORTCUT', t));
      case 'akey_notify':
        final spec = NotifySpec(title: await _text(b, 'TITLE', t), body: await _text(b, 'BODY', t));
        await _action(ActionType.notify, spec.value);
      case 'akey_say':
        await _action(ActionType.say, await _text(b, 'TEXT', t));
      case 'akey_sound':
        await _action(ActionType.sound, b.fieldText('SOUND', 'Glass'));
      case 'akey_clipboard_set':
        await _action(ActionType.clipboard, await _text(b, 'TEXT', t));
      case 'akey_lock':
        await _action(ActionType.lockScreen, '');

      // --- キーボード・マウス ---
      case 'akey_keys':
        await _action(ActionType.keystroke, await _text(b, 'KEYS', t));
      case 'akey_type':
        await _action(ActionType.typeText, await _text(b, 'TEXT', t));
      case 'akey_click':
        await _action(ActionType.mouseClick, b.fieldText('BUTTON', 'left'));

      // --- LED・画面 ---
      case 'akey_led':
        final color = (await _text(b, 'COLOR', t)).trim();
        // チェックボックスは JSON では true / false（古い形では "TRUE" / "FALSE"）
        final checked = b.field('CLEAR');
        final clear = checked == true || checked == 'TRUE' ? ':clear' : '';
        await _action(ActionType.led, '${b.fieldText('MODE', 'solid')}:${_hexOr(color, '#ffffff')}$clear');
      case 'akey_led_off':
        await _action(ActionType.led, 'off:#000000');
      case 'akey_display_text':
        final text = clipUtf8(await _text(b, 'TEXT', t), DisplayContent.maxBytes);
        await _action(ActionType.display, text);
      case 'akey_display_icon':
        await _action(
          ActionType.displayIcon,
          displayIconValue(
            icon: DisplayIcon.fromId(b.fieldText('ICON')) ?? DisplayIcon.check,
            color: _hexOr((await _text(b, 'COLOR', t)).trim(), '#34c759'),
            label: clipUtf8(await _text(b, 'LABEL', t), DisplayContent.maxLabelBytes),
          ),
        );
      case 'akey_timer':
        // 単位の欄が無い古いブロックは秒
        final unit = b.fieldText('UNIT', 'sec') == 'min' ? 60 : 1;
        final sec = (toNumber(await _eval(b.input('SECONDS'), t)) * unit).round().clamp(1, DisplayContent.maxTimerSeconds);
        await _action(
          ActionType.timer,
          timerValue(seconds: sec, label: clipUtf8(await _text(b, 'LABEL', t), DisplayContent.maxLabelBytes)),
        );
      case 'akey_display_clear':
        await _action(ActionType.display, '');

      // --- イベント ---
      case 'akey_send_message':
        sendMessage(b.fieldText('NAME'), await _eval(b.input('VALUE'), t));

      // --- 制御 ---
      case 'akey_wait':
        final sec = toNumber(await _eval(b.input('SECONDS'), t));
        await _sleep((sec.clamp(0, 86400) * 1000).round(), t);
      case 'akey_wait_until':
        while (!toBool(await _eval(b.input('COND'), t))) {
          await _sleep(50, t);
        }
      case 'controls_repeat_ext':
        final n = toNumber(await _eval(b.input('TIMES'), t)).floor();
        for (var i = 0; i < n; i++) {
          await _execChain(b.input('DO'), t);
          await _yield(t);
        }
      case 'akey_forever':
        while (true) {
          await _execChain(b.input('DO'), t);
          await _yield(t);
        }
      case 'controls_whileUntil':
        final until = b.fieldText('MODE') == 'UNTIL';
        while (toBool(await _eval(b.input('BOOL'), t)) != until) {
          await _execChain(b.input('DO'), t);
          await _yield(t);
        }
      case 'controls_if':
        final elseIfs = (b.extraState['elseIfCount'] as num?)?.toInt() ?? 0;
        final hasElse = b.extraState['hasElse'] == true;
        for (var i = 0; i <= elseIfs; i++) {
          if (toBool(await _eval(b.input('IF$i'), t))) {
            await _execChain(b.input('DO$i'), t);
            return;
          }
        }
        if (hasElse) await _execChain(b.input('ELSE'), t);
      case 'akey_toggle':
        final second = _toggleSecond[b.id] ?? false;
        _toggleSecond[b.id] = !second;
        await _execChain(b.input(second ? 'B' : 'A'), t);
      case 'akey_stop':
        if (b.fieldText('WHAT') == 'all') stopAll();
        throw const _StopScript();

      // --- 変数 ---
      case 'variables_set':
        _assign(_varName(b), await _eval(b.input('VALUE'), t), t);
      case 'math_change':
        final name = _varName(b);
        _assign(name, normalizeNumber(toNumber(_lookup(name, t)) + toNumber(await _eval(b.input('DELTA'), t))), t);

      // --- 自作ブロック ---
      case 'procedures_callnoreturn':
        await _call(b, t);
      case 'procedures_ifreturn':
        if (toBool(await _eval(b.input('CONDITION'), t))) {
          throw _Return(await _eval(b.input('VALUE'), t));
        }

      default:
        // 知らないブロック（値のブロックが単独で置かれているなど）は飛ばす
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // 値
  // ---------------------------------------------------------------------------

  Future<String> _text(ProgramBlock b, String input, _Thread t) async => toText(await _eval(b.input(input), t));

  Future<Object?> _eval(ProgramBlock? b, _Thread t) async {
    if (b == null) return null;
    switch (b.type) {
      case 'math_number':
        return normalizeNumber(num.tryParse(b.fieldText('NUM', '0')) ?? 0);
      case 'text':
        return b.fieldText('TEXT');
      case 'logic_boolean':
        return b.fieldText('BOOL') == 'TRUE';
      case 'akey_colour':
        return b.fieldText('COLOUR', '#ffffff');
      case 'math_arithmetic':
        final a = toNumber(await _eval(b.input('A'), t));
        final c = toNumber(await _eval(b.input('B'), t));
        return normalizeNumber(switch (b.fieldText('OP')) {
          'MINUS' => a - c,
          'MULTIPLY' => a * c,
          'DIVIDE' => c == 0 ? 0 : a / c,
          'POWER' => pow(a, c),
          _ => a + c,
        });
      case 'math_random_int':
        var lo = toNumber(await _eval(b.input('FROM'), t)).round();
        var hi = toNumber(await _eval(b.input('TO'), t)).round();
        if (lo > hi) (lo, hi) = (hi, lo);
        return lo + _random.nextInt(hi - lo + 1);
      case 'math_modulo':
        final a = toNumber(await _eval(b.input('DIVIDEND'), t));
        final c = toNumber(await _eval(b.input('DIVISOR'), t));
        return c == 0 ? 0 : normalizeNumber(a % c);
      case 'logic_compare':
        final a = await _eval(b.input('A'), t);
        final c = await _eval(b.input('B'), t);
        final cmp = compareValues(a, c);
        return switch (b.fieldText('OP')) {
          'NEQ' => cmp != 0,
          'LT' => cmp < 0,
          'LTE' => cmp <= 0,
          'GT' => cmp > 0,
          'GTE' => cmp >= 0,
          _ => cmp == 0,
        };
      case 'logic_operation':
        final a = toBool(await _eval(b.input('A'), t));
        if (b.fieldText('OP') == 'OR') return a || toBool(await _eval(b.input('B'), t));
        return a && toBool(await _eval(b.input('B'), t));
      case 'logic_negate':
        return !toBool(await _eval(b.input('BOOL'), t));
      case 'text_join':
        final n = (b.extraState['itemCount'] as num?)?.toInt() ?? 2;
        final buf = StringBuffer();
        for (var i = 0; i < n; i++) {
          buf.write(toText(await _eval(b.input('ADD$i'), t)));
        }
        return buf.toString();
      case 'akey_join':
        return '${toText(await _eval(b.input('A'), t))}${toText(await _eval(b.input('B'), t))}';
      case 'text_length':
        return toText(await _eval(b.input('VALUE'), t)).runes.length;
      case 'akey_text_contains':
        final s = toText(await _eval(b.input('TEXT'), t)).toLowerCase();
        return s.contains(toText(await _eval(b.input('PART'), t)).toLowerCase());
      case 'variables_get':
        return _lookup(_varName(b), t) ?? 0;
      case 'akey_text':
        return b.fieldText('TEXT');
      case 'akey_app_name':
      case 'akey_shortcut_name':
        return b.fieldText('NAME');
      case 'akey_key_combo':
        return b.fieldText('KEYS');
      case 'procedures_callreturn':
        return _call(b, t);
      case 'akey_is_led_on':
        return host.ledOn;
      case 'akey_is_connected':
        return host.connected;
      case 'akey_is_key_down':
        return _keyDown;
      case 'akey_front_app':
        return host.frontApp();
      case 'akey_clipboard':
        return host.clipboard();
      case 'akey_battery':
        return host.batteryLevel();
      case 'akey_volume_level':
        return host.volumeLevel();
      case 'akey_now':
        final now = DateTime.now();
        return switch (b.fieldText('UNIT')) {
          'hour' => now.hour,
          'minute' => now.minute,
          'second' => now.second,
          'weekday' => const ['月', '火', '水', '木', '金', '土', '日'][now.weekday - 1],
          'day' => now.day,
          'month' => now.month,
          _ => 0,
        };
      case 'akey_message_value':
        return t.messageValue ?? '';
      default:
        return null;
    }
  }

  // ---------------------------------------------------------------------------
  // 自作ブロック（関数）
  // ---------------------------------------------------------------------------

  static const _maxDepth = 64;

  /// 自作ブロックを呼ぶ。引数はその呼び出しの中だけの変数になる。戻り値（値を返す定義のとき）を返す
  Future<Object?> _call(ProgramBlock call, _Thread t) async {
    final name = '${call.extraState['name'] ?? ''}';
    ProgramBlock? def;
    for (final b in _program().topBlocks) {
      if ((b.type == 'procedures_defnoreturn' || b.type == 'procedures_defreturn') && b.fieldText('NAME') == name) {
        def = b;
        break;
      }
    }
    if (def == null) throw Exception('自作ブロック「$name」の定義がありません');
    if (t.scopes.length >= _maxDepth) throw Exception('自作ブロックの呼び出しが深すぎます（$_maxDepth 段まで）');
    final params = def.extraState['params'];
    final names = [
      if (params is List)
        for (final p in params)
          if (p is Map && p['name'] is String) p['name'] as String,
    ];
    final scope = <String, Object?>{};
    for (var i = 0; i < names.length; i++) {
      scope[names[i]] = await _eval(call.input('ARG$i'), t);
    }
    t.scopes.add(scope);
    final caller = t.current;
    try {
      await _execChain(def.input('STACK'), t);
      return def.type == 'procedures_defreturn' ? await _eval(def.input('RETURN'), t) : null;
    } on _Return catch (r) {
      return r.value;
    } finally {
      t.scopes.removeLast();
      t.current = caller;
    }
  }

  // ---------------------------------------------------------------------------
  // 変数
  // ---------------------------------------------------------------------------

  /// 変数を読む。自作ブロックの中では、引数が同じ名前の変数より優先される
  Object? _lookup(String name, _Thread t) {
    if (t.scopes.isNotEmpty && t.scopes.last.containsKey(name)) return t.scopes.last[name];
    return _vars[name];
  }

  void _assign(String name, Object? value, _Thread t) {
    if (t.scopes.isNotEmpty && t.scopes.last.containsKey(name)) {
      t.scopes.last[name] = value;
    } else {
      _setVariable(name, value);
    }
  }

  String _varName(ProgramBlock b) {
    final id = b.fieldVariableId('VAR');
    return _program().variableNames[id] ?? id ?? '';
  }

  void _setVariable(String name, Object? value, {String source = 'program'}) {
    if (name.isEmpty) return;
    final v = value is num ? normalizeNumber(value) : value;
    if (_vars[name] == v && _vars.containsKey(name)) return;
    _vars[name] = v;
    bus.publish(VariableAppEvent(name, v, source: source));
    _changed();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), () => unawaited(saveVariables()));
  }

  /// API から変数を書き換える
  void setVariable(String name, Object? value, {String source = 'api'}) {
    if (value != null && value is! num && value is! String && value is! bool) {
      throw const FormatException('変数の値は数・文字・true / false のどれかにしてください');
    }
    _setVariable(name, value, source: source);
  }

  /// プログラムで作られている変数の名前（値が未設定のものも含む）
  /// 自作ブロックの引数は除く
  List<String> get variableNames {
    final program = _program();
    final params = <String>{
      for (final b in program.topBlocks)
        if (b.type.startsWith('procedures_def') && b.extraState['params'] is List)
          for (final p in b.extraState['params'] as List)
            if (p is Map && p['name'] is String) p['name'] as String,
    };
    final names = {...program.variableNames.values.where((n) => !params.contains(n)), ..._vars.keys};
    return names.toList()..sort();
  }

  String _hatLabel(ProgramBlock hat) => switch (hat.type) {
        'akey_when_gesture' => 'AKey が ${ButtonEventType.fromWireName(hat.fieldText('GESTURE'))?.label ?? ''} されたとき',
        'akey_when_message' => 'メッセージ ${hat.fieldText('NAME')} を受け取ったとき',
        'akey_when_key' => 'キーが${hat.fieldText('STATE') == 'press' ? '押された' : '離された'}とき',
        'akey_when_connection' => '接続が変わったとき',
        'akey_when_start' => '開始したとき',
        'akey_every' => '${hat.fieldText('SECONDS')} 秒ごと',
        'akey_when_timer_done' => 'タイマーが終わったとき',
        _ => hat.type,
      };

  /// 画面の更新はまとめて行う（ブロックが速く進むときに描き直しすぎない）
  void _changed({bool immediate = false}) {
    if (immediate) {
      _notifyTimer?.cancel();
      _notifyTimer = null;
      notifyListeners();
      return;
    }
    _notifyTimer ??= Timer(const Duration(milliseconds: 50), () {
      _notifyTimer = null;
      notifyListeners();
    });
  }
}

// ---------------------------------------------------------------------------
// 値の変換（Scratch に近いゆるい型）
// ---------------------------------------------------------------------------

num normalizeNumber(num n) {
  if (n is double && n.isFinite && n == n.roundToDouble() && n.abs() < 1e15) return n.toInt();
  return n;
}

String toText(Object? v) => switch (v) {
      null => '',
      bool b => b ? 'true' : 'false',
      double d => normalizeNumber(d) is int ? '${d.toInt()}' : d.toString(),
      _ => '$v',
    };

num toNumber(Object? v) => switch (v) {
      num n => n,
      bool b => b ? 1 : 0,
      String s => num.tryParse(s.trim()) ?? 0,
      _ => 0,
    };

bool toBool(Object? v) => switch (v) {
      null => false,
      bool b => b,
      num n => n != 0,
      String s => s.isNotEmpty && s != '0' && s.toLowerCase() != 'false',
      _ => true,
    };

/// 両方が数として読めるなら数で、そうでなければ大文字小文字を無視した文字で比べる
int compareValues(Object? a, Object? b) {
  num? asNum(Object? v) => switch (v) {
        num n => n,
        String s when s.trim().isNotEmpty => num.tryParse(s.trim()),
        bool _ => null,
        _ => null,
      };
  final x = asNum(a), y = asNum(b);
  if (x != null && y != null) return x.compareTo(y);
  return toText(a).toLowerCase().compareTo(toText(b).toLowerCase());
}

String clipUtf8(String s, int maxBytes) {
  if (utf8.encode(s).length <= maxBytes) return s;
  final runes = s.runes.toList();
  while (runes.isNotEmpty && utf8.encode(String.fromCharCodes(runes)).length > maxBytes) {
    runes.removeLast();
  }
  return String.fromCharCodes(runes);
}

String _hexOr(String v, String fallback) {
  try {
    parseHexColor(v);
    return v;
  } catch (_) {
    return fallback;
  }
}
