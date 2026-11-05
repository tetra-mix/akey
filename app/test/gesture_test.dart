import 'package:akey_companion/src/core/events.dart';
import 'package:akey_companion/src/core/led_controller.dart';
import 'package:akey_companion/src/protocol/akey_protocol.dart';
import 'package:akey_companion/src/transport/gesture_recognizer.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('GestureRecognizer', () {
    late List<ButtonEventType> events;
    late GestureRecognizer g;

    setUp(() {
      events = [];
      g = GestureRecognizer(onEvent: (t, _) => events.add(t));
    });

    test('single click fires after the double-click window', () {
      fakeAsync((async) {
        g.down();
        async.elapse(const Duration(milliseconds: 80));
        g.up();
        expect(events, [ButtonEventType.press, ButtonEventType.release]);
        async.elapse(const Duration(milliseconds: 300));
        expect(events.last, ButtonEventType.click);
      });
    });

    test('double click', () {
      fakeAsync((async) {
        g.down();
        async.elapse(const Duration(milliseconds: 60));
        g.up();
        async.elapse(const Duration(milliseconds: 100));
        g.down();
        async.elapse(const Duration(milliseconds: 60));
        g.up();
        async.elapse(const Duration(milliseconds: 500));
        expect(events.where((e) => e.isGesture), [ButtonEventType.doubleClick]);
      });
    });

    test('long press fires while held and suppresses click', () {
      fakeAsync((async) {
        g.down();
        async.elapse(const Duration(milliseconds: 650));
        expect(events.last, ButtonEventType.longPress);
        g.up();
        async.elapse(const Duration(milliseconds: 500));
        expect(events.where((e) => e.isGesture), [ButtonEventType.longPress]);
      });
    });

    test('double click disabled → immediate click', () {
      fakeAsync((async) {
        g.config = const DeviceConfig(doubleClickMs: 0);
        g.down();
        async.elapse(const Duration(milliseconds: 50));
        g.up();
        expect(events.last, ButtonEventType.click);
      });
    });
  });

  test('clearOnPress acknowledges the whole gesture', () async {
    final bus = EventBus();
    final led = LedController(bus);
    await led.set(const LedState(mode: LedMode.blink, r: 255, clearOnPress: true));

    ButtonEvent ev(ButtonEventType t) => ButtonEvent(type: t, seq: 0);
    expect(led.consumeAcknowledgement(ev(ButtonEventType.press)), isTrue);
    expect(led.state.isOff, isTrue);
    expect(led.consumeAcknowledgement(ev(ButtonEventType.release)), isTrue);
    expect(led.consumeAcknowledgement(ev(ButtonEventType.click)), isTrue);
    // 次の操作は通常どおり
    expect(led.consumeAcknowledgement(ev(ButtonEventType.press)), isFalse);
    led.dispose();
    await bus.close();
  });

  test('clearOnPress: click then held long press is fully acknowledged', () async {
    final bus = EventBus();
    final led = LedController(bus);
    await led.set(const LedState(mode: LedMode.solid, r: 255, clearOnPress: true));

    ButtonEvent ev(ButtonEventType t) => ButtonEvent(type: t, seq: 0);
    for (final t in [
      ButtonEventType.press,
      ButtonEventType.release,
      ButtonEventType.press,
      ButtonEventType.click,
      ButtonEventType.longPress,
      ButtonEventType.release,
    ]) {
      expect(led.consumeAcknowledgement(ev(t)), isTrue, reason: t.wireName);
    }
    expect(led.consumeAcknowledgement(ev(ButtonEventType.press)), isFalse);
    led.dispose();
    await bus.close();
  });
}
