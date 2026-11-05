import 'package:akey_companion/src/protocol/akey_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ButtonEvent', () {
    test('decode / encode', () {
      final e = ButtonEvent.decode([0x12, 7, 0x58, 0x02])!;
      expect(e.type, ButtonEventType.longPress);
      expect(e.seq, 7);
      expect(e.durationMs, 600);
      expect(e.encode(), [0x12, 7, 0x58, 0x02]);
    });

    test('unknown type is ignored', () {
      expect(ButtonEvent.decode([0x99, 0, 0, 0]), isNull);
      expect(ButtonEvent.decode([0x01]), isNull);
    });
  });

  group('LedState', () {
    test('binary round trip', () {
      const s = LedState(mode: LedMode.blink, r: 1, g: 2, b: 3, periodMs: 800, repeat: 5);
      expect(s.encode(), [2, 1, 2, 3, 0x20, 0x03, 5]);
      final d = LedState.decode(s.encode());
      expect(d.mode, LedMode.blink);
      expect(d.periodMs, 800);
      expect(d.repeat, 5);
    });

    test('fromJson validates input', () {
      final s = LedState.fromJson({'mode': 'breathe', 'color': '#ff8800', 'periodMs': 1200});
      expect([s.r, s.g, s.b], [255, 136, 0]);
      expect(s.colorHex, '#ff8800');
      expect(s.source, 'api');
      expect(() => LedState.fromJson({}), throwsFormatException);
      expect(() => LedState.fromJson({'mode': 'disco'}), throwsFormatException);
      expect(() => LedState.fromJson({'mode': 'solid', 'color': 'red'}), throwsFormatException);
      expect(() => LedState.fromJson({'mode': 'blink', 'periodMs': 5}), throwsFormatException);
      expect(() => LedState.fromJson({'mode': 'blink', 'repeat': 300}), throwsFormatException);
    });

    test('off clears color and clearOnPress', () {
      final s = LedState.fromJson({'mode': 'off', 'color': '#ffffff', 'clearOnPress': true});
      expect(s.isOff, isTrue);
      expect(s.clearOnPress, isFalse);
      expect(s.colorHex, '#000000');
    });

    test('levelAt matches firmware', () {
      const blink = LedState(mode: LedMode.blink, r: 255, periodMs: 1000, repeat: 2);
      expect(blink.levelAt(100), 1);
      expect(blink.levelAt(600), 0);
      expect(blink.levelAt(1100), 1);
      expect(blink.levelAt(2100), 0); // 繰り返し終了
      const breathe = LedState(mode: LedMode.breathe, periodMs: 1000);
      expect(breathe.levelAt(0), closeTo(0, 1e-9));
      expect(breathe.levelAt(500), closeTo(1, 1e-9));
    });

    test('short hex color', () {
      expect(parseHexColor('#0f0'), [0, 255, 0]);
    });
  });

  test('DeviceConfig round trip', () {
    const c = DeviceConfig(doubleClickMs: 0, longPressMs: 1500, brightness: 200, statusIndicator: false);
    final d = DeviceConfig.decode(c.encode())!;
    expect(d.doubleClickMs, 0);
    expect(d.longPressMs, 1500);
    expect(d.brightness, 200);
    expect(d.statusIndicator, isFalse);
  });

  test('DeviceInfo parse', () {
    final info = DeviceInfo.parse(
      '{"proto":1,"fw":"0.1.0","board":"nanoc6","id":"a1b2c3d4e5f6","led":"rgb"}'.codeUnits,
      name: 'AKey-E5F6',
      fallbackId: 'x',
    );
    expect(info.id, 'a1b2c3d4e5f6');
    expect(info.board, 'nanoc6');
    expect(DeviceInfo.parse([0xff], name: 'n', fallbackId: 'fb').id, 'fb');
  });
}
