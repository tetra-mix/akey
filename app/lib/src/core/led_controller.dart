// LED Controller: アプリが指定している LED 状態を一元管理する。
//   - 画面・API どちらからの指定もここを通る（v1 は最後に書いたものが有効）
//   - 未接続中の指定は保持して、接続時にデバイスへ送る
//   - clearOnPress（次の押下で消灯＝通知の確認）を処理する

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../protocol/akey_protocol.dart';
import '../transport/device_transport.dart';
import 'events.dart';

class LedController extends ChangeNotifier {
  LedController(this._bus);

  final EventBus _bus;
  DeviceTransport? _transport;
  LedState _state = LedState.off;
  DateTime _since = DateTime.now();
  bool _ackInProgress = false;
  bool _clearOnRelease = false;
  bool _keyDown = false;
  Timer? _finiteTimer;

  LedState get state => _state;

  /// 現在の状態になった時刻（画面プレビューのアニメーション用）
  DateTime get since => _since;

  /// LED を設定する。デバイスに届いたら true。
  Future<bool> set(LedState next) async {
    _state = next;
    _since = DateTime.now();
    _finiteTimer?.cancel();
    final duration = next.finiteDuration;
    if (duration != null) {
      // 繰り返し回数が終わるとデバイス側で消灯するので、アプリ側の状態も合わせる
      _finiteTimer = Timer(duration, () {
        if (_state != next) return;
        _state = LedState.off.copyWith(source: next.source);
        _since = DateTime.now();
        notifyListeners();
        _bus.publish(LedAppEvent(_state));
      });
    }
    notifyListeners();
    _bus.publish(LedAppEvent(next));
    return _deliver();
  }

  Future<bool> turnOff({String source = 'app'}) => set(LedState.off.copyWith(source: source));

  /// 接続・切断時に DeviceManager から呼ばれる
  void attach(DeviceTransport? transport) {
    _transport = transport;
    _ackInProgress = false;
    _clearOnRelease = false;
    _keyDown = false;
    if (transport != null && !_state.isOff) {
      _since = DateTime.now();
      _deliver();
    }
  }

  /// ボタンイベントが通知の「確認」操作かどうかを判定する。
  /// 確認操作だった場合は true（Action Engine は実行しない）。
  bool consumeAcknowledgement(ButtonEvent event) {
    if (event.type == ButtonEventType.press) _keyDown = true;
    if (event.type == ButtonEventType.release) _keyDown = false;

    if (_ackInProgress) {
      if (event.type == ButtonEventType.release && _clearOnRelease) {
        _ackInProgress = false;
        _clearOnRelease = false;
      } else if (event.type.isGesture) {
        // 押している最中のジェスチャー（2 回目の長押しなど）なら、離すまで確認扱いを続ける
        if (_keyDown) {
          _clearOnRelease = true;
        } else {
          _ackInProgress = false;
        }
      }
      return true;
    }
    if (event.type == ButtonEventType.press && _state.clearOnPress && !_state.isOff) {
      _ackInProgress = true;
      _clearOnRelease = false;
      turnOff(source: 'acknowledge');
      return true;
    }
    return false;
  }

  Future<bool> _deliver() async {
    final t = _transport;
    if (t == null || !t.isConnected) return false;
    try {
      await t.writeLed(_state);
      return true;
    } catch (e) {
      debugPrint('LED write failed: $e');
      return false;
    }
  }

  @override
  void dispose() {
    _finiteTimer?.cancel();
    super.dispose();
  }
}
