// Display Controller: デバイスの画面に出す内容を一元管理する（LED Controller と同じ考え方）。
//   - 画面・API・レシピのどこからの指定もここを通る（最後に書いたものが有効）
//   - 未接続中の指定は保持して、接続時にデバイスへ送る
//   - 画面の無いデバイスには送らない

import 'package:flutter/foundation.dart';

import '../protocol/akey_protocol.dart';
import '../transport/device_transport.dart';
import 'events.dart';

class DisplayController extends ChangeNotifier {
  DisplayController(this._bus);

  final EventBus _bus;
  DeviceTransport? _transport;
  DisplayContent _content = DisplayContent.clear;

  DisplayContent get content => _content;

  /// 接続中のデバイスに画面があるか
  bool get available => _transport?.info?.hasDisplay ?? false;

  /// 画面を設定する。デバイスに届いたら true。
  Future<bool> set(DisplayContent next) async {
    _content = next;
    notifyListeners();
    _bus.publish(DisplayAppEvent(next));
    return _deliver();
  }

  Future<bool> clear({String source = 'app'}) => set(DisplayContent.clear.copyWith(source: source));

  /// 接続・切断時に DeviceManager から呼ばれる
  void attach(DeviceTransport? transport) {
    _transport = transport;
    notifyListeners();
    // 終わったタイマーは送り直さない（実機では押して消している）
    if (_content.isTimer && _content.remainingSeconds() == 0) _content = DisplayContent.clear;
    if (transport != null && !_content.isClear) _deliver();
  }

  Future<bool> _deliver() async {
    final t = _transport;
    if (t == null || !t.isConnected || !(t.info?.hasDisplay ?? false)) return false;
    try {
      await t.writeDisplay(_content);
      return true;
    } catch (e) {
      debugPrint('display write failed: $e');
      return false;
    }
  }
}
