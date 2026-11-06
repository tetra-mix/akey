// Action Engine: 1 つの動作（アプリを開く・LED・画面など）を実行する。
// どの順で何を実行するかは ProgramRunner（ブロックのプログラム）が決める。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform/platform_adapter.dart';
import '../protocol/akey_protocol.dart';
import 'events.dart';
import 'settings.dart';

class ActionEngine {
  ActionEngine({required this.bus, required this.platform, required this.setLed, required this.setDisplay});

  final EventBus bus;
  final PlatformAdapter platform;
  final Future<bool> Function(LedState) setLed;
  final Future<bool> Function(DisplayContent) setDisplay;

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
        case ActionType.shortcut:
          await platform.runShortcut(action.value);
        case ActionType.notify:
          final n = NotifySpec.parse(action.value);
          await platform.notify(n.title, n.body);
        case ActionType.say:
          await platform.say(action.value);
        case ActionType.sound:
          await platform.playSound(action.value);
        case ActionType.clipboard:
          await platform.setClipboard(action.value);
        case ActionType.lockScreen:
          await platform.lockScreen();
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
}
