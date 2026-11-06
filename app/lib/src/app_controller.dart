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
import 'program/program.dart';
import 'program/runner.dart';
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
  late final ProgramRunner runner;
  late final LocalApiServer api;
  Timer? _programSaveTimer;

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
    actions = ActionEngine(bus: bus, platform: platform, setLed: led.set, setDisplay: display.set);
    runner = ProgramRunner(
      bus: bus,
      host: _RunnerHost(this),
      program: () => Program(settings.program),
      variables: settings.variables,
      saveVariables: () => store.save(settings),
      buttonsCaptured: () => api.captured,
    );
    api = LocalApiServer(
      backend: this,
      port: settings.apiPort,
      token: () => settings.apiToken,
      onCaptureChanged: notifyListeners,
    );

    _logSub = bus.stream.listen((e) {
      // ボタンの押下・解放はログが埋まるので出さない（ジェスチャーのみ）
      if (e is ButtonAppEvent && !e.event.type.isGesture) return;
      log.addFirst(e);
      while (log.length > 200) {
        log.removeLast();
      }
      notifyListeners();
    });

    runner.start();
    await api.start();
    if (api.isRunning) {
      await store.writeApiInfo(port: settings.apiPort, token: settings.apiToken);
    }
    await devices.init();
    runner.runStart();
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

  /// ブロックエディタで編集されたプログラムを反映する（保存は少し待ってまとめて行う）
  void setProgram(Map<String, dynamic> state) {
    settings.program = state;
    runner.programChanged();
    _programSaveTimer?.cancel();
    _programSaveTimer = Timer(const Duration(milliseconds: 500), () => unawaited(store.save(settings)));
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
        if (api.captured) 'capturedBy': api.capturedBy,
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
  int sendMessage(String name, Object? value) => runner.sendMessage(name, value, source: 'api');

  @override
  Map<String, Object?> get variables => {
        // まだ値を入れていない変数は Scratch と同じく 0
        for (final n in runner.variableNames) n: runner.variables[n] ?? 0,
      };

  @override
  void setVariable(String name, Object? value) => runner.setVariable(name, value);

  @override
  Stream<AppEvent> get events => bus.stream;

  @override
  void dispose() {
    _logSub?.cancel();
    _programSaveTimer?.cancel();
    runner.dispose();
    api.stop();
    devices.dispose();
    led.dispose();
    display.dispose();
    bus.close();
    super.dispose();
  }
}

class _RunnerHost implements RunnerHost {
  _RunnerHost(this.c);

  final AppController c;

  @override
  Future<void> runAction(ActionConfig action) => c.actions.run(action);

  @override
  bool get ledOn => !c.led.state.isOff;

  @override
  bool get connected => c.devices.link == LinkState.connected;

  @override
  Future<String> frontApp() => c.platform.frontmostApp();

  @override
  Future<String> clipboard() => c.platform.clipboard();

  @override
  Future<num> batteryLevel() => c.platform.batteryLevel();

  @override
  Future<num> volumeLevel() => c.platform.volumeLevel();
}
