// ブロック画面の「例を追加」で入れられるスクリプトの例。
// 形は Blockly の JSON。変数は {"VAR": {"name": "名前"}} で書き、エディタ側で id に置き換える。

class BlockTemplate {
  const BlockTemplate({required this.title, required this.description, required this.build, this.variables = const []});

  final String title;
  final String description;
  final List<String> variables;
  final List<Map<String, dynamic>> Function() build;

  /// エディタの akey.append に渡す形
  Map<String, dynamic> toJson() => {'blocks': build(), 'variables': variables};
}

// --- 組み立て用の小さな関数 ---

Map<String, dynamic> _b(String type, {Map<String, Object?>? f, Map<String, Object?>? i, Map<String, Object?>? x}) => {
      'type': type,
      'fields': ?f,
      'inputs': ?i,
      'extraState': ?x,
    };

Map<String, dynamic> _blk(Map<String, dynamic> b) => {'block': b};
Map<String, dynamic> _txt(String t) => {'shadow': _b('akey_text', f: {'TEXT': t})};
Map<String, dynamic> _num(num n) => {'shadow': _b('math_number', f: {'NUM': n})};
Map<String, dynamic> _col(String hex) => {'shadow': _b('akey_colour', f: {'COLOUR': hex})};
Map<String, dynamic> _app(String name) => {'shadow': _b('akey_app_name', f: {'NAME': name})};
Map<String, dynamic> _keys(String k) => {'shadow': _b('akey_key_combo', f: {'KEYS': k})};
Map<String, dynamic> _var(String name) => {'VAR': {'name': name}};
Map<String, dynamic> _get(String name) => _blk(_b('variables_get', f: _var(name)));

Map<String, dynamic> _chain(List<Map<String, dynamic>> blocks) {
  for (var k = blocks.length - 2; k >= 0; k--) {
    blocks[k]['next'] = {'block': blocks[k + 1]};
  }
  return blocks.first;
}

/// 「(a) と (b)」で文字をつなぐ
Map<String, dynamic> _join(Map<String, dynamic> a, Map<String, dynamic> b) => _blk(_b('akey_join', i: {'A': a, 'B': b}));

Map<String, dynamic> _icon(String icon, String label, String color) =>
    _b('akey_display_icon', f: {'ICON': icon}, i: {'LABEL': _txt(label), 'COLOR': _col(color)});

Map<String, dynamic> _led(String mode, String color, {bool clearOnPress = false}) =>
    _b('akey_led', f: {'MODE': mode, 'CLEAR': clearOnPress}, i: {'COLOR': _col(color)});

final blockTemplates = <BlockTemplate>[
  BlockTemplate(
    title: 'Zoom のミュートを切り替える',
    description: 'Zoom が手前にあるときだけ、クリックでミュートを切り替え、画面と LED で状態を出す',
    build: () => [
      _chain([
        _b('akey_when_gesture', f: {'GESTURE': 'click'}),
        _b('controls_if', i: {
          'IF0': _blk(_b('akey_text_contains', i: {'TEXT': _blk(_b('akey_front_app')), 'PART': _txt('zoom')})),
          'DO0': _blk(_chain([
            _b('akey_keys', i: {'KEYS': _keys('cmd+shift+a')}),
            _b('akey_toggle', i: {
              'A': _blk(_chain([_icon('mic_off', 'ミュート', '#ff3b30'), _led('solid', '#ff3b30')])),
              'B': _blk(_chain([_icon('mic', '発言中', '#34c759'), _b('akey_led_off')])),
            }),
          ])),
        }),
      ]),
    ],
  ),
  BlockTemplate(
    title: 'ポモドーロタイマー',
    description: '長押しで 25 分のタイマー。終わったら LED と画面で知らせる',
    build: () => [
      _chain([
        _b('akey_when_gesture', f: {'GESTURE': 'long_press'}),
        _b('akey_timer', f: {'UNIT': 'min'}, i: {'SECONDS': _num(25), 'LABEL': _txt('集中')}),
        _led('breathe', '#ff9500'),
      ]),
      _chain([
        _b('akey_when_timer_done'),
        _led('blink', '#34c759', clearOnPress: true),
        _icon('bell', '休憩!', '#34c759'),
      ]),
    ],
  ),
  BlockTemplate(
    title: 'AI エージェントの作業完了を知らせる',
    description: 'API でメッセージ claude_done が届いたら光らせ、完了数を数える。キーを押すと消える',
    variables: ['完了数'],
    build: () => [
      _chain([
        _b('akey_when_message', f: {'NAME': 'claude_done'}),
        _b('math_change', f: _var('完了数'), i: {'DELTA': _num(1)}),
        _led('blink', '#34c759', clearOnPress: true),
        _b('akey_display_icon', f: {'ICON': 'check'}, i: {
          'LABEL': _join(_txt('完了 '), _get('完了数')),
          'COLOR': _col('#34c759'),
        }),
      ]),
    ],
  ),
  BlockTemplate(
    title: '押した回数を数える',
    description: 'クリックで 1 ずつ増やして画面に出す。長押しで 0 に戻す',
    variables: ['回数'],
    build: () => [
      _chain([
        _b('akey_when_gesture', f: {'GESTURE': 'click'}),
        _b('math_change', f: _var('回数'), i: {'DELTA': _num(1)}),
        _b('akey_display_text', i: {'TEXT': _join(_txt('回数: '), _get('回数'))}),
      ]),
      _chain([
        _b('akey_when_gesture', f: {'GESTURE': 'long_press'}),
        _b('variables_set', f: _var('回数'), i: {'VALUE': _num(0)}),
        _b('akey_display_text', i: {'TEXT': _txt('リセット')}),
      ]),
    ],
  ),
  BlockTemplate(
    title: '時間帯で開くアプリを変える',
    description: 'ダブルクリックで、午前は Mail、午後は Slack を開く',
    build: () => [
      _chain([
        _b('akey_when_gesture', f: {'GESTURE': 'double_click'}),
        _b('controls_if', x: {'hasElse': true}, i: {
          'IF0': _blk(_b('logic_compare', f: {'OP': 'LT'}, i: {
            'A': _blk(_b('akey_now', f: {'UNIT': 'hour'})),
            'B': _num(12),
          })),
          'DO0': _blk(_b('akey_open_app', i: {'APP': _app('Mail')})),
          'ELSE': _blk(_b('akey_open_app', i: {'APP': _app('Slack')})),
        }),
      ]),
    ],
  ),
  BlockTemplate(
    title: '長押しで席をはなれる',
    description: '長押しすると、音を鳴らして Mac の画面をロックする',
    build: () => [
      _chain([
        _b('akey_when_gesture', f: {'GESTURE': 'long_press'}),
        _b('akey_sound', f: {'SOUND': 'Submarine'}),
        _b('akey_led_off'),
        _b('akey_display_clear'),
        _b('akey_lock'),
      ]),
    ],
  ),
  BlockTemplate(
    title: '1 時間ごとに休憩を知らせる',
    description: '9〜18 時の間、1 時間ごとに LED をゆっくり光らせる',
    build: () => [
      _chain([
        _b('akey_every', f: {'SECONDS': 3600}),
        _b('controls_if', i: {
          'IF0': _blk(_b('logic_operation', f: {'OP': 'AND'}, i: {
            'A': _blk(_b('logic_compare', f: {'OP': 'GTE'}, i: {'A': _blk(_b('akey_now', f: {'UNIT': 'hour'})), 'B': _num(9)})),
            'B': _blk(_b('logic_compare', f: {'OP': 'LT'}, i: {'A': _blk(_b('akey_now', f: {'UNIT': 'hour'})), 'B': _num(18)})),
          })),
          'DO0': _blk(_chain([
            _led('breathe', '#5ac8fa'),
            _icon('heart', 'ひと休み', '#5ac8fa'),
          ])),
        }),
      ]),
    ],
  ),
];
