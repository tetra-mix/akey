import 'dart:convert';

import 'package:akey_companion/src/core/events.dart';
import 'package:akey_companion/src/core/settings.dart';
import 'package:akey_companion/src/program/program.dart';
import 'package:akey_companion/src/program/runner.dart';
import 'package:akey_companion/src/program/templates.dart';
import 'package:akey_companion/src/protocol/akey_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeHost implements RunnerHost {
  final done = <String>[];
  bool failNext = false;

  @override
  Future<void> runAction(ActionConfig action) async {
    if (failNext) {
      failNext = false;
      throw Exception('だめでした');
    }
    done.add('${action.type.id}:${action.value}');
  }

  @override
  bool ledOn = false;

  @override
  bool connected = true;

  @override
  Future<String> frontApp() async => 'zoom.us';

  @override
  Future<String> clipboard() async => 'クリップの中身';

  @override
  Future<num> batteryLevel() async => 81;

  @override
  Future<num> volumeLevel() async => 25;
}

// --- ブロックの JSON を組み立てる小さな関数 ---
var _n = 0;
Map<String, dynamic> b(String type, {Map<String, Object?>? f, Map<String, Object?>? i, Map<String, dynamic>? x}) => {
      'type': type,
      'id': '${type}_${_n++}',
      'fields': ?f,
      'inputs': ?i,
      'extraState': ?x,
    };
Map<String, dynamic> blk(Map<String, dynamic> block) => {'block': block};
Map<String, dynamic> txt(String t) => {'shadow': {'type': 'text', 'id': 't${_n++}', 'fields': {'TEXT': t}}};
Map<String, dynamic> nb(num v) => {'shadow': {'type': 'math_number', 'id': 'n${_n++}', 'fields': {'NUM': v}}};
Map<String, dynamic> varRef(String id) => {'id': id};

Map<String, dynamic> chain(List<Map<String, dynamic>> blocks) {
  for (var k = blocks.length - 2; k >= 0; k--) {
    blocks[k]['next'] = {'block': blocks[k + 1]};
  }
  return blocks.first;
}

Map<String, dynamic> program(List<Map<String, dynamic>> scripts, {List<Map<String, String>> vars = const []}) => {
      'blocks': {'languageVersion': 0, 'blocks': scripts},
      'variables': vars,
    };

/// 「開く」ブロック（実行したことを記録しやすい）
Map<String, dynamic> open(String name) => b('akey_open_app', i: {'APP': txt(name)});

Future<void> settle([int ms = 30]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late EventBus bus;
  late FakeHost host;
  late Map<String, dynamic> prog;
  late Map<String, Object?> vars;
  late ProgramRunner runner;
  var captured = false;

  setUp(() {
    bus = EventBus();
    host = FakeHost();
    vars = {};
    prog = program([]);
    runner = ProgramRunner(
      bus: bus,
      host: host,
      program: () => Program(prog),
      variables: vars,
      saveVariables: () async {},
      buttonsCaptured: () => captured,
    )..start();
    captured = false;
  });

  tearDown(() async {
    runner.dispose();
    await bus.close();
  });

  void press(ButtonEventType type, {bool acknowledged = false}) =>
      bus.publish(ButtonAppEvent(ButtonEvent(type: type, seq: 0), acknowledged: acknowledged));

  test('gesture hat runs its stack in order; acknowledged presses are ignored', () async {
    prog = program([
      chain([b('akey_when_gesture', f: {'GESTURE': 'click'}), open('A'), open('B')]),
      chain([b('akey_when_gesture', f: {'GESTURE': 'long_press'}), open('L')]),
    ]);
    press(ButtonEventType.click);
    await settle();
    expect(host.done, ['launchApp:A', 'launchApp:B']);
    press(ButtonEventType.click, acknowledged: true);
    press(ButtonEventType.longPress);
    await settle();
    expect(host.done, ['launchApp:A', 'launchApp:B', 'launchApp:L']);
  });

  test('if / else with comparison and variables', () async {
    final setCount = b('variables_set', f: {'VAR': varRef('v1')}, i: {'VALUE': nb(0)});
    final loop = b('controls_repeat_ext', i: {
      'TIMES': nb(3),
      'DO': blk(b('math_change', f: {'VAR': varRef('v1')}, i: {'DELTA': nb(2)})),
    });
    final cond = b('controls_if', x: {'hasElse': true}, i: {
      'IF0': blk(b('logic_compare', f: {'OP': 'GTE'}, i: {
        'A': blk(b('variables_get', f: {'VAR': varRef('v1')})),
        'B': nb(6),
      })),
      'DO0': blk(open('big')),
      'ELSE': blk(open('small')),
    });
    prog = program([
      chain([b('akey_when_start'), setCount, loop, cond]),
    ], vars: [{'name': '回数', 'id': 'v1'}]);
    runner.runStart();
    await settle(100);
    expect(vars['回数'], 6);
    expect(host.done, ['launchApp:big']);
  });

  test('toggle alternates between first and second branch', () async {
    prog = program([
      chain([
        b('akey_when_gesture', f: {'GESTURE': 'click'}),
        b('akey_toggle', i: {'A': blk(open('mute')), 'B': blk(open('unmute'))}),
      ]),
    ]);
    for (var k = 0; k < 3; k++) {
      press(ButtonEventType.click);
      await settle();
    }
    expect(host.done, ['launchApp:mute', 'launchApp:unmute', 'launchApp:mute']);
  });

  test('message hat receives value; API count', () async {
    prog = program([
      chain([
        b('akey_when_message', f: {'NAME': 'build_done'}),
        b('akey_display_text', i: {
          'TEXT': blk(b('text_join', x: {'itemCount': 2}, i: {
            'ADD0': txt('結果: '),
            'ADD1': blk(b('akey_message_value')),
          })),
        }),
      ]),
    ]);
    expect(runner.sendMessage('build_done', 'OK', source: 'api'), 1);
    expect(runner.sendMessage('other', null), 0);
    await settle();
    expect(host.done, ['display:結果: OK']);
  });

  test('a running script ignores the same trigger; stop ends forever loops', () async {
    prog = program([
      chain([
        b('akey_when_gesture', f: {'GESTURE': 'click'}),
        b('akey_forever', i: {'DO': blk(b('math_change', f: {'VAR': varRef('v')}, i: {'DELTA': nb(1)}))}),
      ]),
    ], vars: [{'name': 'n', 'id': 'v'}]);
    press(ButtonEventType.click);
    await settle(60);
    expect(runner.runningScripts, hasLength(1));
    press(ButtonEventType.click);
    await settle();
    expect(runner.runningScripts, hasLength(1));
    expect(vars['n'] as num, greaterThan(1));
    runner.stopAll();
    await settle(60);
    expect(runner.runningScripts, isEmpty);
  });

  test('a failing block stops the script and is reported', () async {
    final failing = open('X');
    prog = program([
      chain([b('akey_when_start'), failing, open('never')]),
    ]);
    host.failNext = true;
    runner.runStart();
    await settle();
    expect(host.done, isEmpty);
    expect(runner.errors.keys, [failing['id']]);
  });

  test('sensing blocks and text helpers', () async {
    prog = program([
      chain([
        b('akey_when_start'),
        b('controls_if', i: {
          'IF0': blk(b('logic_operation', f: {'OP': 'AND'}, i: {
            'A': blk(b('akey_text_contains', i: {'TEXT': blk(b('akey_front_app')), 'PART': txt('ZOOM')})),
            'B': blk(b('logic_negate', i: {'BOOL': blk(b('akey_is_led_on'))})),
          })),
          'DO0': blk(b('akey_led', f: {'MODE': 'solid'}, i: {
            'COLOR': {'shadow': {'type': 'akey_colour', 'id': 'c1', 'fields': {'COLOUR': '#ff3b30'}}},
          })),
        }),
        b('akey_led', f: {'MODE': 'blink', 'CLEAR': true}, i: {'COLOR': txt('not a colour')}),
      ]),
    ]);
    runner.runStart();
    await settle();
    expect(host.done, ['led:solid:#ff3b30', 'led:blink:#ffffff:clear']);
  });

  test('Mac blocks: shortcut / notify / say / sound / clipboard / lock', () async {
    prog = program([
      chain([
        b('akey_when_start'),
        b('akey_shortcut', i: {'SHORTCUT': {'shadow': {'type': 'akey_shortcut_name', 'id': 'sc', 'fields': {'NAME': '就寝'}}}}),
        b('akey_notify', i: {'TITLE': txt('AKey'), 'BODY': txt('できました')}),
        b('akey_say', i: {'TEXT': txt('やったね')}),
        b('akey_sound', f: {'SOUND': 'Hero'}),
        b('akey_clipboard_set', i: {'TEXT': blk(b('akey_clipboard'))}),
        b('akey_lock'),
      ]),
    ]);
    runner.runStart();
    await settle();
    expect(host.done, [
      'shortcut:就寝',
      'notify:${jsonEncode({'title': 'AKey', 'body': 'できました'})}',
      'say:やったね',
      'sound:Hero',
      'clipboard:クリップの中身',
      'lockScreen:',
    ]);
  });

  test('Mac sensing reporters: battery and volume', () async {
    prog = program([
      chain([
        b('akey_when_start'),
        b('akey_display_text', i: {
          'TEXT': blk(b('akey_join', i: {'A': blk(b('akey_battery')), 'B': blk(b('akey_volume_level'))})),
        }),
      ]),
    ]);
    runner.runStart();
    await settle();
    expect(host.done, ['display:8125']);
  });

  test('variables can be set from outside and are listed', () async {
    prog = program([], vars: [{'name': '残り', 'id': 'v'}]);
    expect(runner.variableNames, ['残り']);
    runner.setVariable('残り', 5);
    expect(vars['残り'], 5);
    expect(() => runner.setVariable('x', [1]), throwsFormatException);
  });

  test('value conversions behave like Scratch', () {
    expect(toText(3.0), '3');
    expect(toText(2.5), '2.5');
    expect(toText(true), 'true');
    expect(toNumber(' 12 '), 12);
    expect(toNumber('abc'), 0);
    expect(compareValues('10', 9), greaterThan(0));
    expect(compareValues('Apple', 'apple'), 0);
    expect(toBool('false'), isFalse);
    expect(toBool('0'), isFalse);
    expect(toBool('x'), isTrue);
    expect(clipUtf8('あいう', 6), 'あい');
  });

  test('custom blocks: parameters, return values and recursion', () async {
    // 階乗(n) = もし n <= 1 なら 1 を返す、でなければ n × 階乗(n - 1)
    final def = b('procedures_defreturn', f: {'NAME': '階乗'}, x: {
      'params': [{'name': 'n', 'id': 'pn'}],
    }, i: {
      'STACK': blk(b('procedures_ifreturn', i: {
        'CONDITION': blk(b('logic_compare', f: {'OP': 'LTE'}, i: {
          'A': blk(b('variables_get', f: {'VAR': varRef('pn')})),
          'B': nb(1),
        })),
        'VALUE': nb(1),
      })),
      'RETURN': blk(b('math_arithmetic', f: {'OP': 'MULTIPLY'}, i: {
        'A': blk(b('variables_get', f: {'VAR': varRef('pn')})),
        'B': blk(b('procedures_callreturn', x: {'name': '階乗', 'params': ['n']}, i: {
          'ARG0': blk(b('math_arithmetic', f: {'OP': 'MINUS'}, i: {
            'A': blk(b('variables_get', f: {'VAR': varRef('pn')})),
            'B': nb(1),
          })),
        })),
      })),
    });
    final greet = b('procedures_defnoreturn', f: {'NAME': 'あいさつ'}, i: {'STACK': blk(open('hello'))});
    prog = program([
      def,
      greet,
      chain([
        b('akey_when_start'),
        b('procedures_callnoreturn', x: {'name': 'あいさつ'}),
        b('variables_set', f: {'VAR': varRef('r')}, i: {
          'VALUE': blk(b('procedures_callreturn', x: {'name': '階乗', 'params': ['n']}, i: {'ARG0': nb(5)})),
        }),
      ]),
    ], vars: [{'name': 'n', 'id': 'pn'}, {'name': '結果', 'id': 'r'}]);
    runner.runStart();
    await settle(100);
    expect(host.done, ['launchApp:hello']);
    expect(vars['結果'], 120);
    // 引数は変数の一覧に出さず、外の変数も書き換えない
    expect(runner.variableNames, ['結果']);
    expect(vars.containsKey('n'), isFalse);
  });

  test('timer done hat fires when the display timer ends, unless replaced', () async {
    prog = program([chain([b('akey_when_timer_done'), open('done')])]);
    final start = DateTime.now();
    bus.publish(DisplayAppEvent(DisplayContent(timerSeconds: 1, timerEndsAt: start.add(const Duration(milliseconds: 80)))));
    await settle(200);
    expect(host.done, ['launchApp:done']);
    bus.publish(DisplayAppEvent(DisplayContent(timerSeconds: 1, timerEndsAt: DateTime.now().add(const Duration(milliseconds: 80)))));
    await settle(10);
    bus.publish(DisplayAppEvent(const DisplayContent(text: '別の表示')));
    await settle(200);
    expect(host.done, ['launchApp:done']);
  });

  test('clicking a running script stops it; placeholder blocks give their text', () async {
    final hat = b('akey_when_start');
    prog = program([
      chain([
        hat,
        b('akey_keys', i: {'KEYS': {'shadow': {'type': 'akey_key_combo', 'id': 'k', 'fields': {'KEYS': 'cmd+shift+a'}}}}),
        b('akey_open_app', i: {'APP': {'shadow': {'type': 'akey_app_name', 'id': 'a', 'fields': {'NAME': 'Slack'}}}}),
        b('akey_type', i: {'TEXT': {'shadow': {'type': 'akey_text', 'id': 'x', 'fields': {'TEXT': 'hi'}}}}),
        b('akey_wait', i: {'SECONDS': nb(5)}),
      ]),
    ]);
    expect(runner.runScript(hat['id'] as String), isTrue);
    await settle(50);
    expect(host.done, ['keystroke:cmd+shift+a', 'launchApp:Slack', 'typeText:hi']);
    expect(runner.runningScripts, {hat['id']});
    expect(runner.runScript(hat['id'] as String), isFalse);
    await settle(200);
    expect(runner.runningScripts, isEmpty);
  });

  test('timer block uses minutes or seconds', () async {
    prog = program([
      chain([
        b('akey_when_start'),
        b('akey_timer', f: {'UNIT': 'min'}, i: {'SECONDS': nb(1.5), 'LABEL': txt('a')}),
        b('akey_timer', i: {'SECONDS': nb(30), 'LABEL': txt('b')}),
      ]),
    ]);
    runner.runStart();
    await settle();
    expect(host.done.map((d) => (jsonDecode(d.substring('timer:'.length)) as Map)['seconds']), [90, 30]);
  });

  test('inline join block', () async {
    prog = program([
      chain([
        b('akey_when_start'),
        b('akey_display_text', i: {
          'TEXT': blk(b('akey_join', i: {'A': txt('回数: '), 'B': nb(3)})),
        }),
      ]),
    ]);
    runner.runStart();
    await settle();
    expect(host.done, ['display:回数: 3']);
  });

  test('every template is a valid program the runner understands', () {
    for (final t in blockTemplates) {
      final json = t.toJson();
      final p = Program({'blocks': {'blocks': json['blocks']}});
      expect(p.topBlocks, isNotEmpty, reason: t.title);
      for (final hat in p.topBlocks) {
        expect(hatTypes, contains(hat.type), reason: t.title);
      }
    }
  });

  test('every-N-seconds hat repeats and survives unrelated edits', () async {
    prog = program([chain([b('akey_every', f: {'SECONDS': 1}), open('tick')])]);
    runner.programChanged();
    await settle(600);
    prog = program([...(prog['blocks']['blocks'] as List).cast<Map<String, dynamic>>(), chain([b('akey_when_start'), open('x')])]);
    runner.programChanged(); // 関係ない編集ではタイマーを作り直さない
    await settle(600);
    expect(host.done, ['launchApp:tick']);
  });

  test('while an external program captures the key, key hats do not run', () async {
    prog = program([
      chain([b('akey_when_gesture', f: {'GESTURE': 'click'}), open('click')]),
      chain([b('akey_when_key', f: {'STATE': 'press'}), open('press')]),
    ]);
    captured = true;
    press(ButtonEventType.press);
    press(ButtonEventType.click);
    await settle();
    expect(host.done, isEmpty);
    expect(runner.keyDown, isTrue);
    captured = false;
    press(ButtonEventType.click);
    await settle();
    expect(host.done, ['launchApp:click']);
  });
}
