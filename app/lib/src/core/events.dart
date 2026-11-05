// Event Manager: アプリ内のイベントを 1 本のストリームに集め、
// Action Engine・ローカル API・画面のログへ配る。

import 'dart:async';

import '../protocol/akey_protocol.dart';

enum LinkState { disconnected, scanning, connecting, connected }

sealed class AppEvent {
  AppEvent() : timestamp = DateTime.now();
  final DateTime timestamp;

  Map<String, dynamic> toJson();
  String describe();
}

class ButtonAppEvent extends AppEvent {
  ButtonAppEvent(this.event, {this.acknowledged = false});

  final ButtonEvent event;

  /// LED の clearOnPress による「確認」操作だったか（このときアクションは実行しない）
  final bool acknowledged;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'button',
        'event': event.type.wireName,
        'seq': event.seq,
        'durationMs': event.durationMs,
        if (acknowledged) 'acknowledged': true,
        'ts': timestamp.toIso8601String(),
      };

  @override
  String describe() =>
      'ボタン: ${event.type.label}${event.durationMs > 0 ? ' (${event.durationMs}ms)' : ''}'
      '${acknowledged ? ' [通知を確認]' : ''}';
}

class ConnectionAppEvent extends AppEvent {
  ConnectionAppEvent(this.state, {this.device, this.transport, this.message});

  final LinkState state;
  final DeviceInfo? device;
  final String? transport;
  final String? message;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'connection',
        'state': state.name,
        'transport': transport,
        'device': device?.toJson(),
        if (message != null) 'message': message,
        'ts': timestamp.toIso8601String(),
      };

  @override
  String describe() {
    final label = switch (state) {
      LinkState.connected => '接続しました',
      LinkState.connecting => '接続中…',
      LinkState.scanning => '検索中…',
      LinkState.disconnected => '切断されました',
    };
    final name = device?.name;
    return '接続: $label${name != null ? ' ($name)' : ''}${message != null ? ' — $message' : ''}';
  }
}

class LedAppEvent extends AppEvent {
  LedAppEvent(this.led);

  final LedState led;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'led',
        'led': led.toJson(),
        'ts': timestamp.toIso8601String(),
      };

  @override
  String describe() => 'LED: ${led.mode.label} ${led.colorHex} (${led.source})';
}

class DisplayAppEvent extends AppEvent {
  DisplayAppEvent(this.content);

  final DisplayContent content;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'display',
        'display': content.toJson(),
        'ts': timestamp.toIso8601String(),
      };

  @override
  String describe() => content.isClear ? '画面: ステータス表示 (${content.source})' : '画面: 「${content.text}」 (${content.source})';
}

class ActionAppEvent extends AppEvent {
  ActionAppEvent(this.description, {this.error});

  final String description;
  final String? error;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'action',
        'description': description,
        if (error != null) 'error': error,
        'ts': timestamp.toIso8601String(),
      };

  @override
  String describe() => error == null ? 'アクション: $description' : 'アクション失敗: $description — $error';
}

/// ブロックの「メッセージ」（API から、または「メッセージを送る」ブロックから）
class MessageAppEvent extends AppEvent {
  MessageAppEvent(this.name, this.value, {this.source = 'program'});

  final String name;
  final Object? value;
  final String source;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'message',
        'name': name,
        'value': value,
        'source': source,
        'ts': timestamp.toIso8601String(),
      };

  @override
  String describe() => 'メッセージ: $name${value == null || value == '' ? '' : ' = $value'} ($source)';
}

/// 変数の値が変わった
class VariableAppEvent extends AppEvent {
  VariableAppEvent(this.name, this.value, {this.source = 'program'});

  final String name;
  final Object? value;
  final String source;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'variable',
        'name': name,
        'value': value,
        'source': source,
        'ts': timestamp.toIso8601String(),
      };

  @override
  String describe() => '変数: $name = $value ($source)';
}

/// スクリプトの開始・終了・失敗（画面のログ用。外部には出さない）
class ScriptAppEvent extends AppEvent {
  ScriptAppEvent(this.description, {this.error});

  final String description;
  final String? error;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'script',
        'description': description,
        if (error != null) 'error': error,
        'ts': timestamp.toIso8601String(),
      };

  @override
  String describe() => error == null ? 'スクリプト: $description' : 'スクリプト失敗: $description — $error';
}

class EventBus {
  final _controller = StreamController<AppEvent>.broadcast(sync: false);

  Stream<AppEvent> get stream => _controller.stream;

  void publish(AppEvent event) {
    if (!_controller.isClosed) _controller.add(event);
  }

  Future<void> close() => _controller.close();
}
