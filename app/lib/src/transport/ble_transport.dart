// universal_ble を使った実機との通信。

import 'dart:async';

import 'package:universal_ble/universal_ble.dart';

import '../protocol/akey_protocol.dart';
import 'device_transport.dart';

class BleTransport implements DeviceTransport {
  BleTransport({required this.deviceId, required this.deviceName});

  final String deviceId;
  final String deviceName;

  final _buttonController = StreamController<ButtonEvent>.broadcast();
  final _disconnectedController = StreamController<void>.broadcast();
  StreamSubscription<bool>? _connectionSub;
  StreamSubscription<List<int>>? _valueSub;
  DeviceInfo? _info;
  bool _connected = false;

  @override
  String get kind => 'ble';

  @override
  DeviceInfo? get info => _info;

  @override
  Stream<ButtonEvent> get buttonEvents => _buttonController.stream;

  @override
  Stream<void> get disconnected => _disconnectedController.stream;

  @override
  bool get isConnected => _connected;

  @override
  Future<void> connect() async {
    _connectionSub ??= UniversalBle.connectionStream(deviceId).listen((connected) {
      if (!connected && _connected) {
        _connected = false;
        _valueSub?.cancel();
        _valueSub = null;
        _disconnectedController.add(null);
      }
    });

    await UniversalBle.connect(deviceId, timeout: const Duration(seconds: 15));

    try {
      final services = await UniversalBle.discoverServices(deviceId);
      final hasService = services.any((s) => _sameUuid(s.uuid, AKeyUuids.service));
      if (!hasService) {
        throw TransportException('AKey サービスが見つかりません（ファームウェアを確認してください）');
      }

      final infoBytes = await UniversalBle.read(deviceId, AKeyUuids.service, AKeyUuids.info);
      _info = DeviceInfo.parse(infoBytes, name: deviceName, fallbackId: deviceId);
      if (_info!.proto != kProtocolVersion) {
        throw TransportException(
            'プロトコルのバージョンが違います（デバイス: ${_info!.proto}, アプリ: $kProtocolVersion）');
      }

      _valueSub = UniversalBle.characteristicValueStream(deviceId, AKeyUuids.button).listen((bytes) {
        final event = ButtonEvent.decode(bytes);
        if (event != null) _buttonController.add(event);
      });
      await UniversalBle.subscribeNotifications(deviceId, AKeyUuids.service, AKeyUuids.button);
      _connected = true;
    } catch (_) {
      await _valueSub?.cancel();
      _valueSub = null;
      try {
        await UniversalBle.disconnect(deviceId);
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<void> disconnect() async {
    if (!_connected) return;
    try {
      await UniversalBle.disconnect(deviceId);
    } finally {
      if (_connected) {
        _connected = false;
        await _valueSub?.cancel();
        _valueSub = null;
        _disconnectedController.add(null);
      }
    }
  }

  @override
  Future<void> writeLed(LedState state) async {
    if (!_connected) throw TransportException('未接続です');
    await UniversalBle.write(deviceId, AKeyUuids.service, AKeyUuids.led, state.encode());
  }

  @override
  Future<void> writeDisplay(DisplayContent content) async {
    if (!_connected) throw TransportException('未接続です');
    await UniversalBle.write(deviceId, AKeyUuids.service, AKeyUuids.display, content.encode());
  }

  @override
  Future<DeviceConfig?> readConfig() async {
    if (!_connected) return null;
    final bytes = await UniversalBle.read(deviceId, AKeyUuids.service, AKeyUuids.config);
    return DeviceConfig.decode(bytes);
  }

  @override
  Future<void> writeConfig(DeviceConfig config) async {
    if (!_connected) throw TransportException('未接続です');
    await UniversalBle.write(deviceId, AKeyUuids.service, AKeyUuids.config, config.encode());
  }

  @override
  Future<void> dispose() async {
    await _connectionSub?.cancel();
    await _valueSub?.cancel();
    await _buttonController.close();
    await _disconnectedController.close();
  }

  static bool _sameUuid(String a, String b) => a.toLowerCase() == b.toLowerCase();
}
