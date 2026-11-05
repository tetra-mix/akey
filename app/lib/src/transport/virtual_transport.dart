// 仮想デバイス。実機が無くてもアプリ・API の開発ができるようにする。
// 画面上の仮想キーや API（POST /v1/virtual/{event}）からボタン操作を発生させる。

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../protocol/akey_protocol.dart';
import 'device_transport.dart';
import 'gesture_recognizer.dart';

class VirtualTransport extends ChangeNotifier implements DeviceTransport {
  VirtualTransport() {
    _recognizer = GestureRecognizer(onEvent: _emit, config: _config);
  }

  static const _info = DeviceInfo(
    name: 'AKey-Virtual',
    id: 'virtual000000',
    firmware: 'virtual',
    board: 'virtual',
    display: '128x128',
  );

  final _buttonController = StreamController<ButtonEvent>.broadcast();
  final _disconnectedController = StreamController<void>.broadcast();
  late final GestureRecognizer _recognizer;
  DeviceConfig _config = const DeviceConfig();
  bool _connected = false;
  int _seq = 0;

  /// デバイスに書き込まれた LED 状態と、その書き込み時刻（プレビュー表示用）
  LedState ledState = LedState.off;
  DateTime ledSince = DateTime.now();

  /// デバイスに書き込まれた画面の内容
  DisplayContent display = DisplayContent.clear;

  @override
  String get kind => 'virtual';

  @override
  DeviceInfo? get info => _connected ? _info : null;

  @override
  Stream<ButtonEvent> get buttonEvents => _buttonController.stream;

  @override
  Stream<void> get disconnected => _disconnectedController.stream;

  @override
  bool get isConnected => _connected;

  bool get isKeyDown => _recognizer.isPressed;

  @override
  Future<void> connect() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    _connected = true;
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    if (!_connected) return;
    _connected = false;
    _recognizer.reset();
    ledState = LedState.off;
    display = DisplayContent.clear;
    _disconnectedController.add(null);
    notifyListeners();
  }

  /// 仮想キーを押す
  void keyDown() {
    if (!_connected) return;
    _recognizer.down();
    notifyListeners();
  }

  /// 仮想キーを離す
  void keyUp() {
    if (!_connected) return;
    _recognizer.up();
    notifyListeners();
  }

  /// API などから、ジェスチャーをまとめて発生させる
  Future<void> simulate(ButtonEventType type) async {
    if (!_connected) throw TransportException('仮想デバイスは未接続です');
    switch (type) {
      case ButtonEventType.press:
        keyDown();
      case ButtonEventType.release:
        keyUp();
      case ButtonEventType.click:
        _emit(ButtonEventType.press, 0);
        _emit(ButtonEventType.release, 80);
        _emit(ButtonEventType.click, 0);
      case ButtonEventType.doubleClick:
        _emit(ButtonEventType.press, 0);
        _emit(ButtonEventType.release, 80);
        _emit(ButtonEventType.press, 0);
        _emit(ButtonEventType.release, 80);
        _emit(ButtonEventType.doubleClick, 0);
      case ButtonEventType.longPress:
        _emit(ButtonEventType.press, 0);
        _emit(ButtonEventType.longPress, _config.longPressMs);
        _emit(ButtonEventType.release, _config.longPressMs + 100);
    }
  }

  void _emit(ButtonEventType type, int durationMs) {
    final event = ButtonEvent(type: type, seq: _seq, durationMs: durationMs);
    _seq = (_seq + 1) & 0xFF;
    _buttonController.add(event);
  }

  @override
  Future<void> writeLed(LedState state) async {
    if (!_connected) throw TransportException('未接続です');
    ledState = state;
    ledSince = DateTime.now();
    notifyListeners();
  }

  @override
  Future<void> writeDisplay(DisplayContent content) async {
    if (!_connected) throw TransportException('未接続です');
    display = content;
    notifyListeners();
  }

  @override
  Future<DeviceConfig?> readConfig() async => _connected ? _config : null;

  @override
  Future<void> writeConfig(DeviceConfig config) async {
    _config = config;
    _recognizer.config = config;
  }

  @override
  Future<void> dispose() async {
    _recognizer.reset();
    await _buttonController.close();
    await _disconnectedController.close();
    super.dispose();
  }
}
