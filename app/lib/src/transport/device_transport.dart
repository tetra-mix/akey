// BLE Transport の抽象。実機（BLE）と仮想デバイスを同じ形で扱う。

import 'dart:async';

import '../protocol/akey_protocol.dart';

abstract class DeviceTransport {
  /// 'ble' または 'virtual'
  String get kind;

  /// 接続後に取得したデバイス情報
  DeviceInfo? get info;

  /// デバイスから届いたボタンイベント
  Stream<ButtonEvent> get buttonEvents;

  /// 接続が切れたときに発火する（ユーザー操作による切断を含む）
  Stream<void> get disconnected;

  bool get isConnected;

  /// 接続してサービスを確認するまで完了しない。失敗時は例外。
  Future<void> connect();

  Future<void> disconnect();

  Future<void> writeLed(LedState state);

  /// 画面に表示する（info.hasDisplay のデバイスのみ）
  Future<void> writeDisplay(DisplayContent content);

  Future<DeviceConfig?> readConfig();

  Future<void> writeConfig(DeviceConfig config);

  Future<void> dispose();
}

class TransportException implements Exception {
  TransportException(this.message);
  final String message;
  @override
  String toString() => message;
}
