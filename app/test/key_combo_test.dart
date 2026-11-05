import 'package:akey_companion/src/platform/key_combo.dart';
import 'package:akey_companion/src/platform/platform_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('modifier + character', () {
    final k = KeyCombo.parse('Cmd + Shift + 4');
    expect(k.label, '⌘⇧4');
    expect(k.toChannelArgs(), {'char': '4', 'modifiers': ['command', 'shift']});
  });

  test('special key uses key code', () {
    expect(KeyCombo.parse('enter').toChannelArgs(), {'keyCode': 36, 'modifiers': <String>[]});
    expect(KeyCombo.parse('ctrl+opt+left').label, '⌥⌃←');
  });

  test('plus key', () {
    expect(KeyCombo.parse('cmd++').key, '+');
  });

  test('invalid specs', () {
    for (final s in ['', 'cmd+', 'hyper+c', 'cmd+abc']) {
      expect(() => KeyCombo.parse(s), throwsA(isA<ActionFailure>()), reason: s);
    }
  });
}
