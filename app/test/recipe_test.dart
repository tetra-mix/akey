import 'package:akey_companion/src/core/settings.dart';
import 'package:akey_companion/src/program/program.dart';
import 'package:akey_companion/src/protocol/akey_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

/// スクリプト（きっかけ → 下につながるブロック）を型の列にする
List<String> chainTypes(ProgramBlock? b) => [for (var x = b; x != null; x = x.next) x.type];

ProgramBlock hatFor(Program p, String gesture) =>
    p.topBlocks.firstWhere((b) => b.type == 'akey_when_gesture' && b.fieldText('GESTURE') == gesture);

void main() {
  test('version 1 settings migrate to blocks', () {
    final s = AppSettings.fromJson({
      'assignments': {
        'click': {'type': 'keystroke', 'value': 'cmd+c'},
        'double_click': {'type': 'none', 'value': ''},
      },
      'apiToken': 'x' * 32,
    });
    final p = Program(s.program);
    final click = hatFor(p, 'click');
    expect(chainTypes(click.next), ['akey_keys']);
    expect(click.next!.input('KEYS')!.fieldText('KEYS'), 'cmd+c');
    // 割り当てなしのジェスチャーはスクリプトを作らない
    expect(p.topBlocks.where((b) => b.fieldText('GESTURE') == 'double_click'), isEmpty);
    // 書かれていないジェスチャーは以前の既定値
    expect(chainTypes(hatFor(p, 'long_press').next), ['akey_media']);
  });

  test('version 2 recipes migrate with toggle, led and wait', () {
    final s = AppSettings.fromJson({
      'version': 2,
      'recipes': {
        'click': [
          {'type': 'volume', 'value': 'mute'},
          {'type': 'led', 'value': 'solid:#ff3b30'},
          {'type': 'toggle', 'value': ''},
          {'type': 'volume', 'value': 'unmute'},
          {'type': 'led', 'value': 'off:#000000'},
        ],
        'double_click': [
          {'type': 'wait', 'value': '1500'},
          {'type': 'led', 'value': 'blink:#123456'},
          {'type': 'timer', 'value': '{"seconds":90,"label":"休憩"}'},
        ],
        'long_press': [],
      },
      'apiToken': 'x' * 32,
    });
    final p = Program(s.program);
    final toggle = hatFor(p, 'click').next!;
    expect(toggle.type, 'akey_toggle');
    expect(chainTypes(toggle.input('A')), ['akey_volume', 'akey_led']);
    expect(chainTypes(toggle.input('B')), ['akey_volume', 'akey_led_off']);
    expect(toggle.input('A')!.next!.input('COLOR')!.fieldText('COLOUR'), '#ff3b30');

    final dbl = hatFor(p, 'double_click').next!;
    expect(chainTypes(dbl), ['akey_wait', 'akey_led', 'akey_timer']);
    expect(dbl.input('SECONDS')!.fieldText('NUM'), '1.5');
    // パレットに無い色は文字のブロックで入れる
    expect(dbl.next!.input('COLOR')!.type, 'akey_text');
    expect(dbl.next!.input('COLOR')!.fieldText('TEXT'), '#123456');
    expect(dbl.next!.next!.input('LABEL')!.fieldText('TEXT'), '休憩');
    // 90 秒は分で割り切れないので秒のまま
    expect(dbl.next!.next!.fieldText('UNIT'), 'sec');
    expect(dbl.next!.next!.input('SECONDS')!.fieldText('NUM'), '90');
  });

  test('program and variables round trip', () {
    final s = AppSettings.defaults();
    s.variables['回数'] = 3;
    final back = AppSettings.fromJson(s.toJson());
    expect(back.program, s.program);
    expect(back.variables, {'回数': 3});
    expect(Program(back.program).topBlocks.length, 3);
  });

  test('led block value', () {
    final s = ledStateOf('breathe:#ff7800');
    expect(s.mode, LedMode.breathe);
    expect(s.colorHex, '#ff7800');
    expect(ledValueOf(s), 'breathe:#ff7800');
    expect(ledStateOf('garbage').mode, LedMode.solid);
    expect(ledStateOf('blink:#00ff00:clear').clearOnPress, isTrue);
    expect(ledStateOf('blink:#00ff00').clearOnPress, isFalse);
    expect(ledValueOf(ledStateOf('blink:#00ff00:clear')), 'blink:#00ff00:clear');
    expect(waitMs('999999'), 60000);
  });

  test('older programs are upgraded to the new input blocks', () {
    Map<String, dynamic> textShadow(String t) => {'shadow': {'type': 'text', 'id': 's', 'fields': {'TEXT': t}}};
    final state = {
      'blocks': {
        'blocks': [
          {
            'type': 'akey_when_gesture',
            'fields': {'GESTURE': 'click'},
            'next': {
              'block': {
                'type': 'akey_open_app',
                'inputs': {'APP': textShadow('Slack')},
                'next': {
                  'block': {
                    'type': 'akey_keys',
                    'inputs': {'KEYS': textShadow('cmd+c')},
                    'next': {
                      'block': {
                        'type': 'akey_display_text',
                        'inputs': {'TEXT': textShadow('Hi')},
                        'next': {'block': {'type': 'akey_timer', 'inputs': {'SECONDS': {'shadow': {'type': 'math_number', 'fields': {'NUM': 300}}}}}},
                      },
                    },
                  },
                },
              },
            },
          },
        ],
      },
    };
    final p = Program(upgradeProgram(state));
    final open = p.topBlocks.single.next!;
    expect(open.input('APP')!.type, 'akey_app_name');
    expect(open.input('APP')!.fieldText('NAME'), 'Slack');
    expect(open.next!.input('KEYS')!.type, 'akey_key_combo');
    expect(open.next!.input('KEYS')!.fieldText('KEYS'), 'cmd+c');
    expect(open.next!.next!.input('TEXT')!.type, 'akey_text');
    expect(open.next!.next!.next!.fieldText('UNIT'), 'sec');
    // 2 回かけても変わらない
    expect(upgradeProgram(cloneJson(p.state)), p.state);
  });
}
