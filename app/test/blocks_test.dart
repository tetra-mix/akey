import 'dart:convert';

import 'package:akey_companion/src/core/action_engine.dart';
import 'package:akey_companion/src/core/events.dart';
import 'package:akey_companion/src/core/settings.dart';
import 'package:akey_companion/src/platform/platform_adapter.dart';
import 'package:akey_companion/src/protocol/akey_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('display icon / timer', () {
    test('icon encode', () {
      final d = DisplayContent.fromJson({'icon': 'mic_off', 'fg': '#ff0000', 'text': 'ミュート'});
      final b = d.encode();
      expect(b.sublist(0, 8), [2, 255, 0, 0, 0, 0, 0, DisplayIcon.micOff.index]);
      expect(utf8.decode(b.sublist(8)), 'ミュート');
      expect(DisplayIcon.micOff.index, 7); // ファームウェアの番号と一致させる
    });

    test('timer encode uses remaining seconds', () {
      final start = DateTime(2026, 1, 1, 12);
      final d = timerOf(timerValue(seconds: 300, label: '休憩'), start: start);
      final b = d.encode(start.add(const Duration(seconds: 100)));
      expect(b[0], 3);
      expect(b[7] | (b[8] << 8), 200);
      expect(utf8.decode(b.sublist(9)), '休憩');
      expect(d.remainingSeconds(start.add(const Duration(minutes: 10))), 0);
    });

    test('validation', () {
      expect(() => DisplayContent.fromJson({'icon': 'nope'}), throwsFormatException);
      expect(() => DisplayContent.fromJson({'timer': 0}), throwsFormatException);
      expect(() => DisplayContent.fromJson({'timer': 10, 'text': 'あ' * 30}), throwsFormatException);
      expect(DisplayContent.fromJson({'icon': 'star'}).isClear, isFalse);
    });
  });

  test('volume value', () {
    expect(VolumeOp.parse('set:120').level, 100);
    expect(VolumeOp.parse('set:30').value, 'set:30');
    expect(VolumeOp.parse('???').kind, 'up');
  });

  test('http spec round trip', () {
    final s = HttpRequestSpec.parse(const HttpRequestSpec(method: 'PUT', url: 'https://x/y', body: '{}').value);
    expect([s.method, s.url, s.body], ['PUT', 'https://x/y', '{}']);
    expect(HttpRequestSpec.parse('broken').method, 'POST');
  });

  test('toggle alternates upper and lower steps', () {
    final engine = ActionEngine(
      bus: EventBus(),
      settings: AppSettings.defaults,
      platform: UnsupportedPlatformAdapter(),
      setLed: (_) async => true,
      setDisplay: (_) async => true,
    );
    final recipe = [
      const ActionConfig(type: ActionType.wait, value: '0'),
      const ActionConfig(type: ActionType.toggle),
      const ActionConfig(type: ActionType.wait, value: '1'),
      const ActionConfig(type: ActionType.wait, value: '2'),
    ];
    expect(engine.stepsToRun(recipe, 'click'), [0]);
    expect(engine.stepsToRun(recipe, 'click'), [2, 3]);
    expect(engine.stepsToRun(recipe, 'click'), [0]);
    expect(engine.stepsToRun(recipe, 'other'), [0]);
    expect(engine.stepsToRun([recipe[0]], 'x'), [0]);
  });
}
