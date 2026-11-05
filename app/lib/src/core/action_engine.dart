// Action Engine: ジェスチャーに割り当てられたレシピ（ブロックの並び）を上から順に実行する。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform/platform_adapter.dart';
import '../protocol/akey_protocol.dart';
import 'events.dart';
import 'settings.dart';

class ActionEngine {
  ActionEngine({required this.bus, required this.settings, required this.platform, required this.setLed, required this.setDisplay});

  final EventBus bus;
  final AppSettings Function() settings;
  final PlatformAdapter platform;
  final Future<bool> Function(LedState) setLed;
  final Future<bool> Function(DisplayContent) setDisplay;

  /// 実行中のジェスチャー（同じレシピを重ねて走らせない）
  final _running = <ButtonEventType>{};

  /// 「交互に切り替え」の次の番（true = 下側）。キーはジェスチャー名など
  final _toggleSecond = <String, bool>{};
  StreamSubscription<AppEvent>? _sub;

  void start() {
    _sub = bus.stream.listen((e) {
      if (e is ButtonAppEvent && e.event.type.isGesture && !e.acknowledged) {
        runForGesture(e.event.type);
      }
    });
  }

  Future<void> stop() async => _sub?.cancel();

  bool isSupported(ActionType type) => platform.supportedActions.contains(type);

  /// アクションを実行する。結果はイベントとして流す。失敗時は例外も投げる。
  Future<void> run(ActionConfig action) async {
    try {
      if (!isSupported(action.type)) {
        throw ActionFailure('${platform.osName} では「${action.type.label}」は使えません');
      }
      switch (action.type) {
        case ActionType.none:
          return;
        case ActionType.launchApp:
          await platform.launchApp(action.value);
        case ActionType.openUrl:
          await platform.openUrl(action.value);
        case ActionType.mediaPlayPause:
          await platform.mediaPlayPause(action.value);
        case ActionType.keystroke:
          await platform.pressKeys(action.value);
        case ActionType.typeText:
          await platform.typeText(action.value);
        case ActionType.mouseClick:
          await platform.mouseClick(MouseClick.fromId(action.value));
        case ActionType.wait:
          await Future<void>.delayed(Duration(milliseconds: waitMs(action.value)));
        case ActionType.led:
          await setLed(ledStateOf(action.value));
        case ActionType.display:
          await setDisplay(DisplayContent(text: action.value, source: 'recipe'));
        case ActionType.displayIcon:
          await setDisplay(displayIconOf(action.value));
        case ActionType.timer:
          await setDisplay(timerOf(action.value));
        case ActionType.volume:
          await platform.setVolume(VolumeOp.parse(action.value));
        case ActionType.httpRequest:
          await sendHttp(HttpRequestSpec.parse(action.value));
        case ActionType.toggle:
          return; // 区切りなので、それ自体は何もしない
      }
      debugPrint('[action] ${action.describe()}: ok');
      bus.publish(ActionAppEvent(action.describe()));
    } catch (e) {
      debugPrint('[action] ${action.describe()}: $e');
      bus.publish(ActionAppEvent(action.describe(), error: e.toString()));
      rethrow;
    }
  }

  /// 今回実行するブロックの番号。「交互に切り替え」があれば、その上と下を 1 回ごとに入れ替える。
  List<int> stepsToRun(Recipe recipe, String key) {
    final t = recipe.indexWhere((a) => a.type == ActionType.toggle);
    if (t < 0) return [for (var i = 0; i < recipe.length; i++) i];
    final second = _toggleSecond[key] ?? false;
    _toggleSecond[key] = !second;
    return second ? [for (var i = t + 1; i < recipe.length; i++) i] : [for (var i = 0; i < t; i++) i];
  }

  /// 次に「交互に切り替え」の下側を実行するか
  bool nextIsSecond(String key) => _toggleSecond[key] ?? false;

  /// レシピを上から順に実行する。途中で失敗したらそこで止めて例外を投げる。
  Future<void> runRecipe(Recipe recipe, {String key = 'manual'}) async {
    for (final i in stepsToRun(recipe, key)) {
      await run(recipe[i]);
    }
  }

  /// HTTP リクエストを送る（10 秒でタイムアウト、4xx / 5xx は失敗にする）
  static Future<void> sendHttp(HttpRequestSpec spec) async {
    final uri = Uri.tryParse(spec.url.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
      throw ActionFailure('http / https の URL を指定してください');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.openUrl(spec.method, uri).timeout(const Duration(seconds: 10));
      if (spec.body.isNotEmpty && spec.method != 'GET') {
        final body = spec.body.trim();
        final isJson = body.startsWith('{') || body.startsWith('[');
        req.headers.contentType = isJson ? ContentType.json : ContentType('text', 'plain', charset: 'utf-8');
        req.add(utf8.encode(spec.body));
      }
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
      if (res.statusCode >= 400) throw ActionFailure('HTTP ${res.statusCode} が返りました');
    } on TimeoutException {
      throw ActionFailure('10 秒以内に応答がありませんでした');
    } on SocketException catch (e) {
      throw ActionFailure('接続できません: ${e.message}');
    } finally {
      client.close(force: true);
    }
  }

  /// ボタンイベントから呼ばれたときは例外を握りつぶす（結果はイベントで通知済み）
  Future<void> runForGesture(ButtonEventType gesture) async {
    final recipe = settings().recipes[gesture] ?? const [];
    if (recipe.isEmpty || !_running.add(gesture)) return;
    try {
      await runRecipe(recipe, key: gesture.wireName);
    } catch (_) {
    } finally {
      _running.remove(gesture);
    }
  }
}
