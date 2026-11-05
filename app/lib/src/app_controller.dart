// 各モジュールを組み立ててつなぐ。UI とローカル API はここを通して操作する。

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'api/local_api_server.dart';
import 'core/action_engine.dart';
import 'core/device_manager.dart';
import 'core/display_controller.dart';
import 'core/events.dart';
import 'core/led_controller.dart';
import 'core/settings.dart';
import 'platform/platform_adapter.dart';
import 'protocol/akey_protocol.dart';

class AppController extends ChangeNotifier implements ApiBackend {
  AppController({SettingsStore? store, PlatformAdapter? platform})
      : store = store ?? SettingsStore(),
        platform = platform ?? PlatformAdapter.create();

  final SettingsStore store;
  final PlatformAdapter platform;
  final EventBus bus = EventBus();

  late AppSettings settings;
  late final LedController led;
  late final DisplayController display;
  late final DeviceManager devices;
  late final ActionEngine actions;
  late final LocalApiServer api;

  /// 画面の「イベントログ」用（新しい順・最大 200 件）
  final Queue<AppEvent> log = Queue();
  StreamSubscription<AppEvent>? _logSub;

  Future<void> init() async {
    settings = await store.load();
    led = LedController(bus);
    display = DisplayController(bus);
    devices = DeviceManager(
      bus: bus,
      led: led,
      display: display,
      settings: () => settings,
      saveSettings: saveSettings,
      onButton: _handleButton,
    );
    actions = ActionEngine(bus: bus, settings: () => settings, platform: platform, setLed: led.set, setDisplay: display.set);
    api = LocalApiServer(backend: this, port: settings.apiPort, token: () => settings.apiToken);

    _logSub = bus.stream.listen((e) {
      // ボタンの押下・解放はログが埋まるので出さない（ジェスチャーのみ）
      if (e is ButtonAppEvent && !e.event.type.isGesture) return;
      log.addFirst(e);
      while (log.length > 200) {
        log.removeLast();
      }
      notifyListeners();
    });

    actions.start();
    await api.start();
    if (api.isRunning) {
      await store.writeApiInfo(port: settings.apiPort, token: settings.apiToken);
    }
    await devices.init();
    notifyListeners();
  }

  void _handleButton(ButtonEvent event) {
    final acknowledged = led.consumeAcknowledgement(event);
    bus.publish(ButtonAppEvent(event, acknowledged: acknowledged));
  }

  Future<void> saveSettings() async {
    await store.save(settings);
    notifyListeners();
  }

  Future<void> setRecipe(ButtonEventType gesture, Recipe recipe) async {
    settings.recipes[gesture] = [...recipe];
    await saveSettings();
  }

  Future<void> regenerateToken() async {
    settings.apiToken = AppSettings.generateToken();
    await saveSettings();
    await api.dropClients();
    await store.writeApiInfo(port: settings.apiPort, token: settings.apiToken);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // ApiBackend
  // ---------------------------------------------------------------------------

  @override
  Map<String, dynamic> status() => {
        'connection': devices.link.name,
        'transport': devices.transport?.kind,
        'device': devices.info?.toJson(),
        'led': led.state.toJson(),
        'display': display.content.toJson(),
      };

  @override
  LedState get ledState => led.state;

  @override
  Future<bool> setLed(LedState state) => led.set(state);

  @override
  DisplayContent get displayContent => display.content;

  @override
  Future<bool> setDisplay(DisplayContent content) => display.set(content);

  @override
  Future<void> simulateButton(ButtonEventType type) async {
    final v = devices.virtualDevice;
    if (v == null) throw ApiConflict('仮想デバイスに接続していません');
    await v.simulate(type);
  }

  @override
  Stream<AppEvent> get events => bus.stream;

  @override
  void dispose() {
    _logSub?.cancel();
    actions.stop();
    api.stop();
    devices.dispose();
    led.dispose();
    display.dispose();
    bus.close();
    super.dispose();
  }
}
