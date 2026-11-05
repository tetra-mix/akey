// Device Manager: デバイスの検出・接続・再接続を管理する。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import '../protocol/akey_protocol.dart';
import '../transport/ble_transport.dart';
import '../transport/device_transport.dart';
import '../transport/virtual_transport.dart';
import 'events.dart';
import 'display_controller.dart';
import 'led_controller.dart';
import 'settings.dart';

class DeviceManager extends ChangeNotifier {
  DeviceManager({
    required this.bus,
    required this.led,
    required this.display,
    required this.settings,
    required this.saveSettings,
    required this.onButton,
  });

  final EventBus bus;
  final LedController led;
  final DisplayController display;
  final AppSettings Function() settings;
  final Future<void> Function() saveSettings;
  final void Function(ButtonEvent event) onButton;

  LinkState _link = LinkState.disconnected;
  DeviceTransport? _transport;
  DeviceConfig? _deviceConfig;
  AvailabilityState _bluetooth = AvailabilityState.unknown;
  final Map<String, BleDevice> _scanResults = {};
  bool _scanning = false;
  String? _reconnectTarget;
  String? _lastError;
  Timer? _scanTimeout;
  Timer? _retryTimer;
  final List<StreamSubscription<dynamic>> _transportSubs = [];
  StreamSubscription<BleDevice>? _scanSub;
  StreamSubscription<AvailabilityState>? _availabilitySub;

  LinkState get link => _link;
  DeviceTransport? get transport => _transport;
  DeviceInfo? get info => _transport?.info;
  DeviceConfig? get deviceConfig => _deviceConfig;
  AvailabilityState get bluetooth => _bluetooth;
  bool get isScanning => _scanning;
  bool get isReconnecting => _reconnectTarget != null;
  String? get lastError => _lastError;
  List<BleDevice> get scanResults {
    final list = _scanResults.values.toList();
    list.sort((a, b) => (b.rssi ?? -999).compareTo(a.rssi ?? -999));
    return list;
  }

  VirtualTransport? get virtualDevice {
    final t = _transport;
    return t is VirtualTransport ? t : null;
  }

  Future<void> init() async {
    _scanSub = UniversalBle.scanStream.listen(_onScanResult);
    _availabilitySub = UniversalBle.availabilityStream.listen(_onAvailability);
    try {
      _onAvailability(await UniversalBle.getBluetoothAvailabilityState());
    } catch (e) {
      _lastError = 'Bluetooth の状態を取得できません: $e';
      notifyListeners();
    }
  }

  void _onAvailability(AvailabilityState state) {
    final was = _bluetooth;
    _bluetooth = state;
    notifyListeners();
    if (state == AvailabilityState.poweredOn && was != AvailabilityState.poweredOn) {
      final s = settings();
      if (_transport == null && s.autoReconnect && s.lastDeviceId != null) {
        _startReconnect(s.lastDeviceId!);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // スキャン
  // ---------------------------------------------------------------------------

  Future<void> startScan({Duration timeout = const Duration(seconds: 15)}) async {
    _lastError = null;
    if (_bluetooth != AvailabilityState.poweredOn) {
      _lastError = _bluetoothMessage();
      notifyListeners();
      return;
    }
    if (_scanning) await _stopScanInternal();
    _scanResults.clear();
    _scanning = true;
    if (_transport == null) _setLink(LinkState.scanning);
    notifyListeners();
    try {
      await UniversalBle.startScan(scanFilter: ScanFilter(withServices: [AKeyUuids.service]));
    } catch (e) {
      _scanning = false;
      _lastError = 'スキャンを開始できません: $e';
      if (_transport == null) _setLink(LinkState.disconnected);
      notifyListeners();
      return;
    }
    _scanTimeout?.cancel();
    if (_reconnectTarget == null) {
      _scanTimeout = Timer(timeout, () => stopScan());
    }
  }

  Future<void> stopScan() async {
    await _stopScanInternal();
    if (_transport == null && _link == LinkState.scanning && _reconnectTarget == null) {
      _setLink(LinkState.disconnected);
    }
    notifyListeners();
  }

  Future<void> _stopScanInternal() async {
    _scanTimeout?.cancel();
    if (!_scanning) return;
    _scanning = false;
    try {
      await UniversalBle.stopScan();
    } catch (_) {}
  }

  void _onScanResult(BleDevice device) {
    if (!_scanning) return;
    _scanResults[device.deviceId] = device;
    notifyListeners();
    final target = _reconnectTarget;
    if (target != null && device.deviceId == target && _link != LinkState.connecting) {
      connectBle(device.deviceId, device.name ?? settings().lastDeviceName ?? 'AKey', fromReconnect: true);
    }
  }

  // ---------------------------------------------------------------------------
  // 接続
  // ---------------------------------------------------------------------------

  Future<void> connectBle(String deviceId, String name, {bool fromReconnect = false}) async {
    if (_link == LinkState.connecting) return;
    if (!fromReconnect) _cancelReconnect();
    await _stopScanInternal();
    await _detachTransport(userInitiated: true);

    final t = BleTransport(deviceId: deviceId, deviceName: name);
    final attempt = ++_attempt;
    _lastError = null;
    _setLink(LinkState.connecting, message: name);
    try {
      await t.connect();
    } catch (e) {
      await t.dispose();
      if (attempt != _attempt) return; // 接続中に取り消された
      _lastError = '接続できませんでした: $e';
      _setLink(LinkState.disconnected, message: _lastError);
      if (fromReconnect && _reconnectTarget != null) _scheduleReconnectScan();
      return;
    }
    if (attempt != _attempt) {
      // 接続処理中にユーザーが切断・取り消しをした
      try {
        await t.disconnect();
      } catch (_) {}
      await t.dispose();
      return;
    }

    _reconnectTarget = null;
    final s = settings();
    s.lastDeviceId = deviceId;
    s.lastDeviceName = name;
    unawaited(saveSettings());
    await _attach(t);
  }

  Future<void> connectVirtual() async {
    if (_link == LinkState.connecting) return;
    _cancelReconnect();
    await _stopScanInternal();
    await _detachTransport(userInitiated: true);
    final t = VirtualTransport();
    final attempt = ++_attempt;
    _setLink(LinkState.connecting, message: '仮想デバイス');
    await t.connect();
    if (attempt != _attempt) {
      await t.dispose();
      return;
    }
    await _attach(t);
  }

  Future<void> _attach(DeviceTransport t) async {
    _transport = t;
    _transportSubs
      ..add(t.buttonEvents.listen(onButton))
      ..add(t.disconnected.listen((_) => _onLinkLost(t)));
    if (t is VirtualTransport) {
      t.addListener(notifyListeners);
    }
    try {
      _deviceConfig = await t.readConfig();
    } catch (_) {
      _deviceConfig = null;
    }
    if (_transport != t) return; // 設定読み込み中に切断された
    _setLink(LinkState.connected);
    led.attach(t);
    display.attach(t);
  }

  bool _userDisconnecting = false;

  /// 接続試行の世代。切断・取り消しで進め、進行中の接続結果を捨てる。
  int _attempt = 0;

  /// ユーザー操作による切断（自動再接続しない）
  Future<void> disconnect() async {
    _attempt++;
    _cancelReconnect();
    await _stopScanInternal();
    await _detachTransport(userInitiated: true);
    _setLink(LinkState.disconnected);
  }

  /// 保存済みの接続先を忘れる
  Future<void> forgetDevice() async {
    final s = settings();
    s.lastDeviceId = null;
    s.lastDeviceName = null;
    await saveSettings();
    await disconnect();
  }

  Future<void> _detachTransport({required bool userInitiated}) async {
    final t = _transport;
    if (t == null) return;
    _userDisconnecting = userInitiated;
    try {
      await t.disconnect();
    } catch (_) {}
    await _cleanup(t);
    _userDisconnecting = false;
  }

  Future<void> _cleanup(DeviceTransport t) async {
    if (_transport != t) return;
    _transport = null;
    _deviceConfig = null;
    led.attach(null);
    display.attach(null);
    for (final s in _transportSubs) {
      await s.cancel();
    }
    _transportSubs.clear();
    if (t is VirtualTransport) t.removeListener(notifyListeners);
    await t.dispose();
  }

  Future<void> _onLinkLost(DeviceTransport t) async {
    if (_transport != t || _userDisconnecting) return;
    final wasBle = t.kind == 'ble';
    final id = t is BleTransport ? t.deviceId : null;
    await _cleanup(t);
    _setLink(LinkState.disconnected, message: 'デバイスとの接続が切れました');
    final s = settings();
    if (wasBle && id != null && s.autoReconnect) {
      _startReconnect(id);
    }
  }

  // ---------------------------------------------------------------------------
  // 自動再接続: スキャンして見つかり次第つなぐ
  // ---------------------------------------------------------------------------

  void _startReconnect(String deviceId) {
    _reconnectTarget = deviceId;
    notifyListeners();
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(milliseconds: 500), () {
      if (_reconnectTarget != null && _transport == null) startScan();
    });
  }

  void _scheduleReconnectScan() {
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 3), () {
      if (_reconnectTarget != null && _transport == null) startScan();
    });
  }

  void _cancelReconnect() {
    _reconnectTarget = null;
    _retryTimer?.cancel();
  }

  // ---------------------------------------------------------------------------
  // デバイス設定
  // ---------------------------------------------------------------------------

  Future<void> writeDeviceConfig(DeviceConfig config) async {
    final t = _transport;
    if (t == null) throw TransportException('未接続です');
    await t.writeConfig(config);
    _deviceConfig = config;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------

  void _setLink(LinkState state, {String? message}) {
    _link = state;
    notifyListeners();
    bus.publish(ConnectionAppEvent(
      state,
      device: _transport?.info,
      transport: _transport?.kind,
      message: message,
    ));
  }

  String _bluetoothMessage() => switch (_bluetooth) {
        AvailabilityState.poweredOff => 'Bluetooth がオフになっています',
        AvailabilityState.unauthorized =>
          'Bluetooth の使用が許可されていません（システム設定 > プライバシーとセキュリティ > Bluetooth）',
        AvailabilityState.unsupported => 'この Mac では Bluetooth を使えません（entitlements を確認してください）',
        AvailabilityState.resetting => 'Bluetooth を再起動中です',
        _ => 'Bluetooth の準備ができていません',
      };

  String get bluetoothMessage => _bluetoothMessage();

  @override
  void dispose() {
    _scanSub?.cancel();
    _availabilitySub?.cancel();
    _scanTimeout?.cancel();
    _retryTimer?.cancel();
    super.dispose();
  }
}
