import 'package:akey_companion/src/core/settings.dart';
import 'package:akey_companion/src/protocol/akey_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('version 1 settings migrate to one-block recipes', () {
    final s = AppSettings.fromJson({
      'assignments': {
        'click': {'type': 'keystroke', 'value': 'cmd+c'},
        'double_click': {'type': 'none', 'value': ''},
      },
      'apiToken': 'x' * 32,
    });
    expect(s.recipes[ButtonEventType.click]!.single.value, 'cmd+c');
    expect(s.recipes[ButtonEventType.doubleClick], isEmpty);
    expect(s.recipes[ButtonEventType.longPress]!.single.type, ActionType.mediaPlayPause);
  });

  test('recipes round trip', () {
    final s = AppSettings.defaults();
    s.recipes[ButtonEventType.click] = [
      const ActionConfig(type: ActionType.launchApp, value: 'Slack'),
      const ActionConfig(type: ActionType.wait, value: '800'),
      const ActionConfig(type: ActionType.led, value: 'blink:#00ff00'),
    ];
    final back = AppSettings.fromJson(s.toJson());
    expect([for (final a in back.recipes[ButtonEventType.click]!) a.type],
        [ActionType.launchApp, ActionType.wait, ActionType.led]);
  });

  test('led block value', () {
    final s = ledStateOf('breathe:#ff7800');
    expect(s.mode, LedMode.breathe);
    expect(s.colorHex, '#ff7800');
    expect(ledValueOf(s), 'breathe:#ff7800');
    expect(ledStateOf('garbage').mode, LedMode.solid);
    expect(waitMs('999999'), 60000);
  });
}
