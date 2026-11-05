// ファームウェアと同じジェスチャー判定（仮想デバイス用）。
// 押下・解放を入力すると、PRESS / RELEASE / CLICK / DOUBLE_CLICK / LONG_PRESS を出力する。

import 'dart:async';

import '../protocol/akey_protocol.dart';

class GestureRecognizer {
  GestureRecognizer({required this.onEvent, DeviceConfig config = const DeviceConfig()})
      : _config = config;

  final void Function(ButtonEventType type, int durationMs) onEvent;
  DeviceConfig _config;

  bool _pressed = false;
  bool _longFired = false;
  bool _clickPending = false;
  bool _secondPress = false;
  final _stopwatch = Stopwatch();
  Timer? _longTimer;
  Timer? _clickTimer;

  DeviceConfig get config => _config;
  set config(DeviceConfig c) => _config = c;

  bool get isPressed => _pressed;

  void down() {
    if (_pressed) return;
    _pressed = true;
    _longFired = false;
    if (_clickPending) {
      _clickTimer?.cancel();
      _clickPending = false;
      _secondPress = true;
    } else {
      _secondPress = false;
    }
    _stopwatch
      ..reset()
      ..start();
    onEvent(ButtonEventType.press, 0);
    _longTimer = Timer(Duration(milliseconds: _config.longPressMs), () {
      if (!_pressed) return;
      _longFired = true;
      if (_secondPress) {
        onEvent(ButtonEventType.click, 0);
        _secondPress = false;
      }
      onEvent(ButtonEventType.longPress, _stopwatch.elapsedMilliseconds);
    });
  }

  void up() {
    if (!_pressed) return;
    _pressed = false;
    _longTimer?.cancel();
    final held = _stopwatch.elapsedMilliseconds;
    onEvent(ButtonEventType.release, held);
    if (_longFired) {
      _secondPress = false;
      return;
    }
    if (_secondPress) {
      _secondPress = false;
      onEvent(ButtonEventType.doubleClick, 0);
    } else if (_config.doubleClickMs == 0) {
      onEvent(ButtonEventType.click, 0);
    } else {
      _clickPending = true;
      _clickTimer = Timer(Duration(milliseconds: _config.doubleClickMs), () {
        if (!_clickPending) return;
        _clickPending = false;
        onEvent(ButtonEventType.click, 0);
      });
    }
  }

  void reset() {
    _longTimer?.cancel();
    _clickTimer?.cancel();
    _pressed = false;
    _longFired = false;
    _clickPending = false;
    _secondPress = false;
  }
}
