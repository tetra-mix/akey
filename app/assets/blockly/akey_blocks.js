// AKey のブロック定義とエディタ。Flutter アプリの WebView の中で動く。
//
// ここではブロックの「編集」だけを行い、実行はしない。組んだプログラムは
// Blockly の JSON（serialization.workspaces.save）として Flutter に渡し、Dart 側で実行する。
//
// Flutter との通信:
//   JS → Dart: AKeyBridge.postMessage(JSON)   {type: 'ready' | 'change' | 'run' | 'error', ...}
//   Dart → JS: akey.load(state) / akey.append(template) / akey.setRunning(ids) / akey.setWarning(id, text)
//              akey.clearWarnings() / akey.setDark(bool) / akey.setApps(names) / akey.setShortcuts(names)
//   Dart から呼ぶ関数はどれも undefined を返す（WKWebView は戻り値を Dart に渡せないと失敗扱いにするため）

'use strict';

// ---------------------------------------------------------------------------
// 色（Scratch の配色に合わせる）
// ---------------------------------------------------------------------------
const AKEY_COLORS = {
  event: '#FFBF00',
  app: '#4C97FF',
  input: '#9966FF',
  device: '#CF63CF',
  mac: '#0FBD8C',
  control: '#FFAB19',
  sensing: '#5CB1D6',
  operator: '#59C059',
  variable: '#FF8C1A',
  procedure: '#FF6680',
};

// 色のドロップダウン（丸い見本を並べる）
const AKEY_SWATCHES = [
  ['赤', '#ff3b30'], ['オレンジ', '#ff9500'], ['黄', '#ffcc00'], ['緑', '#34c759'],
  ['水色', '#5ac8fa'], ['青', '#007aff'], ['紫', '#af52de'], ['ピンク', '#ff2d55'], ['白', '#ffffff'],
];

function swatch(hex) {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20">` +
    `<circle cx="10" cy="10" r="8" fill="${hex}" stroke="white" stroke-width="2"/></svg>`;
  return 'data:image/svg+xml;utf8,' + encodeURIComponent(svg);
}

const AKEY_ICONS = [
  ['✓ チェック', 'check'], ['✕ バツ', 'cross'], ['⚠ 注意', 'alert'], ['▶ 再生', 'play'],
  ['⏸ 一時停止', 'pause'], ['■ 停止', 'stop'], ['🎤 マイク', 'mic'], ['🔇 ミュート', 'mic_off'],
  ['🔔 ベル', 'bell'], ['♥ ハート', 'heart'], ['★ スター', 'star'],
];

// きっかけ（帽子）ブロック。クリックするとそのスクリプトを実行する
const AKEY_HATS = new Set([
  'akey_when_gesture', 'akey_when_key', 'akey_when_message', 'akey_when_connection',
  'akey_when_start', 'akey_every', 'akey_when_timer_done',
]);

// ---------------------------------------------------------------------------
// 独自の入力欄
// ---------------------------------------------------------------------------

/** 候補を出す文字の欄（アプリ名など）。候補は <datalist id="akey-list-…"> から出る */
class FieldSuggest extends Blockly.FieldTextInput {
  constructor(value, list, config) {
    super(value, null, config);
    this.listName = list;
  }

  static fromJson(options) {
    return new FieldSuggest(Blockly.utils.parsing.replaceMessageReferences(options.text), options.list, options);
  }

  widgetCreate_() {
    const input = super.widgetCreate_();
    if (this.listName) input.setAttribute('list', 'akey-list-' + this.listName);
    input.setAttribute('autocomplete', 'off');
    return input;
  }
}

/**
 * キーの組み合わせの欄。欄をクリックしてから押したキー（cmd+shift+a など）をそのまま記録する。
 * 修飾キーなしの文字は普通に入力できる（"enter" などを手で書いてもよい）
 */
class FieldKeyCombo extends Blockly.FieldTextInput {
  static fromJson(options) {
    return new FieldKeyCombo(Blockly.utils.parsing.replaceMessageReferences(options.text), null, options);
  }

  widgetCreate_() {
    const input = super.widgetCreate_();
    input.placeholder = 'キーを押す';
    input.addEventListener('keydown', (e) => {
      const combo = keyComboOf(e);
      if (!combo) return;
      e.preventDefault();
      e.stopPropagation();
      input.value = combo;
      input.dispatchEvent(new Event('input', { bubbles: true }));
      setTimeout(() => Blockly.WidgetDiv.hide(), 0);
    }, true);
    return input;
  }
}

const KEY_NAMES = {
  ArrowLeft: 'left', ArrowRight: 'right', ArrowUp: 'up', ArrowDown: 'down',
  Home: 'home', End: 'end', PageUp: 'pageup', PageDown: 'pagedown',
  Backspace: 'delete', Delete: 'forwarddelete', Enter: 'enter', Tab: 'tab', Escape: 'esc',
};
const CODE_NAMES = {
  Minus: '-', Equal: '=', BracketLeft: '[', BracketRight: ']', Semicolon: ';', Quote: "'",
  Comma: ',', Period: '.', Slash: '/', Backslash: '\\', Backquote: '`', Space: 'space',
};

/** 記録するキー操作なら "cmd+shift+a" の形で返す。普通の文字入力なら null */
function keyComboOf(e) {
  if (['Meta', 'Shift', 'Control', 'Alt', 'CapsLock', 'Fn'].includes(e.key)) return null;
  const mods = [];
  if (e.metaKey) mods.push('cmd');
  if (e.ctrlKey) mods.push('ctrl');
  if (e.altKey) mods.push('opt');
  if (e.shiftKey) mods.push('shift');
  let key = null;
  if (/^F([1-9]|1[0-2])$/.test(e.key)) key = e.key.toLowerCase();
  else if (KEY_NAMES[e.key]) key = KEY_NAMES[e.key];
  else if (/^Key[A-Z]$/.test(e.code)) key = e.code.slice(3).toLowerCase();
  else if (/^Digit[0-9]$/.test(e.code)) key = e.code.slice(5);
  else if (CODE_NAMES[e.code]) key = CODE_NAMES[e.code];
  if (!key) return null;
  const special = key.length > 1 && !['enter', 'tab', 'esc', 'delete', 'space'].includes(key);
  // 修飾キーなしの文字・Enter・Tab・Esc・Delete は、欄の普通の操作として扱う
  if (!e.metaKey && !e.ctrlKey && !e.altKey && !special) return null;
  return [...mods, key].join('+');
}

// ---------------------------------------------------------------------------
// ブロック定義
// ---------------------------------------------------------------------------
function defineAkeyBlocks() {
  Blockly.fieldRegistry.register('field_suggest', FieldSuggest);
  Blockly.fieldRegistry.register('field_key_combo', FieldKeyCombo);

  const hat = (type, message0, args0, tooltip) => ({
    type, message0, args0: args0 || [], nextStatement: null, style: 'event_blocks', tooltip,
  });
  const stmt = (type, style, message0, args0, tooltip, extra) => Object.assign({
    type, message0, args0: args0 || [], previousStatement: null, nextStatement: null,
    style, inputsInline: true, tooltip,
  }, extra || {});
  const reporter = (type, style, message0, args0, output, tooltip) => ({
    type, message0, args0: args0 || [], output: output === undefined ? null : output, style,
    inputsInline: true, tooltip,
  });
  const dd = (name, options) => ({ type: 'field_dropdown', name, options });
  const val = (name, check) => (check ? { type: 'input_value', name, check } : { type: 'input_value', name });

  Blockly.common.defineBlocksWithJsonArray([
    // --- イベント ---
    hat('akey_when_gesture', 'AKey が %1 されたとき',
      [dd('GESTURE', [['クリック', 'click'], ['ダブルクリック', 'double_click'], ['長押し', 'long_press']])],
      'キーをクリック・ダブルクリック・長押ししたときに、下のブロックを実行します。\nLED の「次の押下で消す」で消したときの押下では動きません。'),
    hat('akey_when_key', 'キーが %1 とき', [dd('STATE', [['押された', 'press'], ['離された', 'release']])],
      'キーを押した瞬間・離した瞬間に実行します（クリックなどの判定を待ちません）。'),
    hat('akey_when_message', 'メッセージ %1 を受け取ったとき', [{ type: 'field_input', name: 'NAME', text: 'build_done' }],
      'API（POST /v1/messages/名前）や「メッセージを送る」ブロックからメッセージが届いたときに実行します。\n送られた値は「受け取った値」で使えます。'),
    hat('akey_when_connection', 'AKey と %1 とき', [dd('STATE', [['つながった', 'connected'], ['切れた', 'disconnected']])],
      'AKey との接続がつながった・切れたときに実行します。'),
    hat('akey_when_start', '▶ 開始したとき', [],
      'アプリを起動したときと、ステージの ▶ を押したときに実行します。'),
    hat('akey_every', '%1 秒ごと', [{ type: 'field_number', name: 'SECONDS', value: 60, min: 1, max: 86400 }],
      '決まった間隔でくり返し実行します（1 秒以上）。'),
    hat('akey_when_timer_done', 'タイマーが終わったとき', [],
      '画面のタイマーが 0 になったときに実行します。途中で画面を書き換えると動きません。'),
    stmt('akey_send_message', 'event_blocks', 'メッセージ %1 を送る（値 %2）',
      [{ type: 'field_input', name: 'NAME', text: 'build_done' }, val('VALUE')],
      '「メッセージを受け取ったとき」のスクリプトを動かします。待たずに次へ進みます。'),

    // --- アプリ・Web ---
    stmt('akey_open_app', 'app_blocks', '%1 を開く', [val('APP')],
      'アプリを開きます（すでに開いていれば手前に出します）。アプリ名を入力すると候補が出ます。'),
    stmt('akey_open_url', 'app_blocks', 'URL %1 を開く', [val('URL')], 'URL をブラウザで開きます（http / https / mailto）。'),
    stmt('akey_media', 'app_blocks', '%1 を再生 / 一時停止', [dd('PLAYER', [['Music', 'Music'], ['Spotify', 'Spotify']])],
      '音楽アプリの再生・一時停止を切り替えます。'),
    stmt('akey_volume', 'app_blocks', '音量を %1', [dd('OP', [
      ['上げる', 'up'], ['下げる', 'down'], ['ミュート切り替え', 'toggleMute'], ['ミュート', 'mute'], ['ミュート解除', 'unmute'],
    ])], 'Mac の音量を変えます。'),
    stmt('akey_volume_set', 'app_blocks', '音量を %1 % にする', [val('LEVEL')], 'Mac の音量を 0〜100 で指定します。'),
    stmt('akey_http', 'app_blocks', 'HTTP %1 %2 本文 %3',
      [dd('METHOD', [['POST', 'POST'], ['GET', 'GET'], ['PUT', 'PUT'], ['DELETE', 'DELETE']]), val('URL'), val('BODY')],
      'HTTP リクエストを送ります（Webhook など）。本文が { で始まれば JSON として送ります。10 秒で打ち切ります。'),

    // --- Mac ---
    stmt('akey_shortcut', 'mac_blocks', 'ショートカット %1 を実行', [val('SHORTCUT')],
      'ショートカット.app のショートカットを実行します。名前を入力すると候補が出ます。終わるまで待ちます。'),
    stmt('akey_notify', 'mac_blocks', '通知 %1 %2', [val('TITLE'), val('BODY')],
      'Mac の通知センターに通知を出します（左がタイトル、右が本文）。初回は通知の許可を求められます。'),
    stmt('akey_say', 'mac_blocks', '%1 と話す', [val('TEXT')],
      'Mac の声で読み上げます。読み終わるまで待ちます。'),
    stmt('akey_sound', 'mac_blocks', 'サウンド %1 を鳴らす', [dd('SOUND', [
      ['Glass（ガラス）', 'Glass'], ['Ping（ピン）', 'Ping'], ['Pop（ポン）', 'Pop'], ['Tink（チン）', 'Tink'],
      ['Hero（ファンファーレ）', 'Hero'], ['Funk（ファンク）', 'Funk'], ['Purr（ごろごろ）', 'Purr'],
      ['Blow（ふっ）', 'Blow'], ['Bottle（ボトル）', 'Bottle'], ['Frog（カエル）', 'Frog'],
      ['Morse（モールス）', 'Morse'], ['Sosumi（ソスミ）', 'Sosumi'], ['Submarine（潜水艦）', 'Submarine'],
      ['Basso（バッソ）', 'Basso'],
    ])], 'Mac のシステムサウンドを鳴らします。'),
    stmt('akey_clipboard_set', 'mac_blocks', '%1 をクリップボードにコピー', [val('TEXT')],
      'クリップボードに文字を入れます（⌘V で貼り付けられる状態にします）。'),
    stmt('akey_lock', 'mac_blocks', '画面をロックする', [],
      'Mac の画面をロックします。離席するときに。'),

    // --- キーボード・マウス ---
    stmt('akey_keys', 'input_blocks', 'キー %1 を押す', [val('KEYS')],
      'キーの組み合わせを押します。欄をクリックしてから実際にキーを押すと記録できます（例: cmd+shift+a）。\n初回は「アクセシビリティ」の許可が必要です。'),
    stmt('akey_type', 'input_blocks', '%1 と入力する', [val('TEXT')],
      '文字をキーボードで入力します。日本語入力がオンだと変換されるので、英数字向けです。'),
    stmt('akey_click', 'input_blocks', 'マウスを %1',
      [dd('BUTTON', [['左クリック', 'left'], ['右クリック', 'right'], ['ダブルクリック', 'double']])],
      '今のマウスカーソルの位置でクリックします。'),

    // --- AKey（LED・画面） ---
    stmt('akey_led', 'device_blocks', 'LED を %1 色 %2 押したら消す %3',
      [dd('MODE', [['点灯', 'solid'], ['点滅', 'blink'], ['呼吸', 'breathe']]), val('COLOR'),
        { type: 'field_checkbox', name: 'CLEAR', checked: false }],
      'AKey の LED を光らせます。色の欄には #ff8800 のような文字も入れられます。\n' +
      '「押したら消す」にチェックすると、次にキーを押したときに消え、そのときの押下では「AKey が〜されたとき」を実行しません（通知の確認用）。'),
    stmt('akey_led_off', 'device_blocks', 'LED を消す', [], 'AKey の LED を消します。'),
    stmt('akey_display_text', 'device_blocks', '画面に %1 と表示', [val('TEXT')],
      '画面付きの AKey に文字を表示します（200 バイトまで）。'),
    stmt('akey_display_icon', 'device_blocks', '画面に %1 %2 色 %3', [dd('ICON', AKEY_ICONS), val('LABEL'), val('COLOR')],
      '画面にアイコンを大きく表示します。文字はアイコンの下に出ます。'),
    stmt('akey_timer', 'device_blocks', '%1 %2 のタイマー %3',
      [val('SECONDS'), dd('UNIT', [['分', 'min'], ['秒', 'sec']]), val('LABEL')],
      '画面にカウントダウンを出します（最大 99 分 59 秒）。終わると「タイマーが終わったとき」が動きます。'),
    stmt('akey_display_clear', 'device_blocks', '画面を元に戻す', [], '画面をステータス表示（デバイス名と接続状態）に戻します。'),
    reporter('akey_colour', 'device_blocks', '%1',
      [dd('COLOUR', AKEY_SWATCHES.map(([alt, hex]) => [{ src: swatch(hex), width: 20, height: 20, alt }, hex]))], 'String',
      '色'),

    // --- 値の欄（影のブロック） ---
    reporter('akey_app_name', 'app_blocks', '%1',
      [{ type: 'field_suggest', name: 'NAME', text: 'Calculator', list: 'apps' }], 'String', 'アプリ名'),
    reporter('akey_shortcut_name', 'mac_blocks', '%1',
      [{ type: 'field_suggest', name: 'NAME', text: '', list: 'shortcuts' }], 'String', 'ショートカット名'),
    reporter('akey_key_combo', 'input_blocks', '%1',
      [{ type: 'field_key_combo', name: 'KEYS', text: 'cmd+c' }], 'String', 'キーの組み合わせ'),
    // Scratch のように、文字の欄は引用符の無い白い丸にする
    reporter('akey_text', 'operator_blocks', '%1', [{ type: 'field_input', name: 'TEXT', text: '' }], 'String', '文字'),

    // --- 制御 ---
    stmt('akey_wait', 'control_blocks', '%1 秒待つ', [val('SECONDS')], '指定した秒数だけ待ちます（小数も使えます）。'),
    stmt('akey_wait_until', 'control_blocks', '%1 まで待つ', [val('COND', 'Boolean')], '条件が成り立つまで待ちます。'),
    {
      type: 'akey_forever', message0: 'ずっと', message1: '%1', args1: [{ type: 'input_statement', name: 'DO' }],
      previousStatement: null, style: 'control_blocks',
      tooltip: '中のブロックをずっとくり返します。止めるにはきっかけのブロックをもう一度クリックするか、ステージの ■ を押します。',
    },
    {
      type: 'akey_toggle', message0: '交互に（1 回目）', message1: '%1', args1: [{ type: 'input_statement', name: 'A' }],
      message2: '2 回目', message3: '%1', args3: [{ type: 'input_statement', name: 'B' }],
      previousStatement: null, nextStatement: null, style: 'control_blocks',
      tooltip: '実行するたびに、1 回目と 2 回目のブロックを交互に実行します（ミュートの切り替えなど）。',
    },
    {
      type: 'akey_stop', message0: '%1 を止める', args0: [dd('WHAT', [['このスクリプト', 'this'], ['すべて', 'all']])],
      previousStatement: null, style: 'control_blocks', tooltip: 'スクリプトを止めます。',
    },

    // --- 調べる ---
    reporter('akey_is_key_down', 'sensing_blocks', 'キーが押されている', [], 'Boolean', '今 AKey のキーが押されているか'),
    reporter('akey_is_led_on', 'sensing_blocks', 'LED が点いている', [], 'Boolean', 'LED が点いているか（点滅・呼吸も含む）'),
    reporter('akey_is_connected', 'sensing_blocks', 'AKey とつながっている', [], 'Boolean', 'AKey と接続しているか'),
    reporter('akey_front_app', 'sensing_blocks', '一番手前のアプリ', [], 'String', '今いちばん手前にあるアプリの名前（例: zoom.us、Google Chrome）'),
    reporter('akey_now', 'sensing_blocks', '現在の %1',
      [dd('UNIT', [['時', 'hour'], ['分', 'minute'], ['秒', 'second'], ['曜日', 'weekday'], ['日', 'day'], ['月', 'month']])],
      null, '今の時刻・日付。曜日は「月」〜「日」の文字です。'),
    reporter('akey_message_value', 'sensing_blocks', '受け取った値', [], null, 'メッセージと一緒に送られた値'),
    reporter('akey_clipboard', 'sensing_blocks', 'クリップボード', [], 'String', '今クリップボードに入っている文字'),
    reporter('akey_battery', 'sensing_blocks', 'バッテリー残量', [], 'Number', 'Mac のバッテリー残量（0〜100）'),
    reporter('akey_volume_level', 'sensing_blocks', '音量', [], 'Number', 'Mac の出力音量（0〜100）'),

    // --- 演算（Blockly 標準に無いもの） ---
    reporter('akey_join', 'operator_blocks', '%1 と %2', [val('A'), val('B')], 'String',
      '2 つの文字をつなげます（例: 「回数: 」と 回数）'),
    reporter('akey_text_contains', 'operator_blocks', '%1 に %2 が含まれる', [val('TEXT'), val('PART')], 'Boolean',
      '文字の中に別の文字が含まれているか（大文字・小文字は区別しません）'),
  ]);

  // 標準ブロックのうち、制御（if・くり返し）は Scratch と同じくオレンジにする
  for (const type of ['controls_if', 'controls_repeat_ext', 'controls_whileUntil']) {
    const original = Blockly.Blocks[type].init;
    Blockly.Blocks[type].init = function () {
      original.call(this);
      this.setStyle('control_blocks');
    };
  }
}

// ---------------------------------------------------------------------------
// ツールボックスのカテゴリ（Scratch のような色の丸）
// ---------------------------------------------------------------------------
class AkeyCategory extends Blockly.ToolboxCategory {
  addColourBorder_() {}

  createIconDom_() {
    const dot = document.createElement('span');
    dot.className = 'akeyCatDot';
    dot.style.background = this.colour_ || '#999';
    return dot;
  }

  setSelected(selected) {
    super.setSelected(selected);
    if (this.rowDiv_) this.rowDiv_.style.backgroundColor = '';
  }
}

// ---------------------------------------------------------------------------
// テーマ
// ---------------------------------------------------------------------------
function makeTheme(dark) {
  const style = (c) => ({ colourPrimary: c, colourSecondary: c, colourTertiary: shade(c) });
  const blockStyles = {
    event_blocks: Object.assign(style(AKEY_COLORS.event), { hat: 'cap' }),
    app_blocks: style(AKEY_COLORS.app),
    input_blocks: style(AKEY_COLORS.input),
    device_blocks: style(AKEY_COLORS.device),
    mac_blocks: style(AKEY_COLORS.mac),
    control_blocks: style(AKEY_COLORS.control),
    loop_blocks: style(AKEY_COLORS.control),
    sensing_blocks: style(AKEY_COLORS.sensing),
    operator_blocks: style(AKEY_COLORS.operator),
    logic_blocks: style(AKEY_COLORS.operator),
    math_blocks: style(AKEY_COLORS.operator),
    text_blocks: style(AKEY_COLORS.operator),
    variable_blocks: style(AKEY_COLORS.variable),
    variable_dynamic_blocks: style(AKEY_COLORS.variable),
    procedure_blocks: style(AKEY_COLORS.procedure),
  };
  const categoryStyles = {};
  for (const [k, c] of Object.entries(AKEY_COLORS)) categoryStyles[k + '_category'] = { colour: c };
  return Blockly.Theme.defineTheme(dark ? 'akey_dark' : 'akey_light', {
    base: Blockly.Themes.Classic,
    blockStyles,
    categoryStyles,
    componentStyles: dark ? {
      workspaceBackgroundColour: '#1e1f24',
      toolboxBackgroundColour: '#26272d',
      toolboxForegroundColour: '#e8e8ea',
      flyoutBackgroundColour: '#2d2e35',
      flyoutForegroundColour: '#e8e8ea',
      flyoutOpacity: 0.97,
      scrollbarColour: '#555',
      insertionMarkerColour: '#fff',
      insertionMarkerOpacity: 0.3,
    } : {
      workspaceBackgroundColour: '#f9f9fb',
      toolboxBackgroundColour: '#ffffff',
      toolboxForegroundColour: '#575e75',
      flyoutBackgroundColour: '#f2f3f7',
      flyoutForegroundColour: '#575e75',
      flyoutOpacity: 0.97,
      scrollbarColour: '#c8c8d0',
    },
    fontStyle: { family: '-apple-system, "Hiragino Sans", sans-serif', weight: '600', size: 12 },
    startHats: true,
  });
}

function shade(hex) {
  const n = parseInt(hex.slice(1), 16);
  const f = (v) => Math.max(0, Math.round(v * 0.8));
  return '#' + [(n >> 16) & 255, (n >> 8) & 255, n & 255].map((v) => f(v).toString(16).padStart(2, '0')).join('');
}

// ---------------------------------------------------------------------------
// ツールボックス（左のカテゴリと、そこから引き出すブロック）
// ---------------------------------------------------------------------------
const text = (t) => ({ shadow: { type: 'akey_text', fields: { TEXT: t } } });
const num = (n) => ({ shadow: { type: 'math_number', fields: { NUM: n } } });
const colour = (hex) => ({ shadow: { type: 'akey_colour', fields: { COLOUR: hex } } });
const appName = (n) => ({ shadow: { type: 'akey_app_name', fields: { NAME: n } } });
const shortcutName = (n) => ({ shadow: { type: 'akey_shortcut_name', fields: { NAME: n } } });
const keyCombo = (k) => ({ shadow: { type: 'akey_key_combo', fields: { KEYS: k } } });
const block = (type, inputs, extra) => Object.assign({ kind: 'block', type }, inputs ? { inputs } : {}, extra || {});
const label = (t) => ({ kind: 'label', text: t });

const AKEY_TOOLBOX = {
  kind: 'categoryToolbox',
  contents: [
    {
      kind: 'category', name: 'イベント', categorystyle: 'event_category', contents: [
        block('akey_when_gesture'),
        block('akey_when_key'),
        block('akey_when_message'),
        block('akey_when_timer_done'),
        block('akey_when_connection'),
        block('akey_when_start'),
        block('akey_every'),
        block('akey_send_message', { VALUE: text('') }),
      ],
    },
    {
      kind: 'category', name: 'アプリ', categorystyle: 'app_category', contents: [
        block('akey_open_app', { APP: appName('Calculator') }),
        block('akey_open_url', { URL: text('https://') }),
        block('akey_media'),
        block('akey_volume'),
        block('akey_volume_set', { LEVEL: num(50) }),
        block('akey_http', { URL: text('https://'), BODY: text('') }),
      ],
    },
    {
      kind: 'category', name: 'Mac', categorystyle: 'mac_category', contents: [
        block('akey_shortcut', { SHORTCUT: shortcutName('') }),
        block('akey_notify', { TITLE: text('AKey'), BODY: text('できました') }),
        block('akey_say', { TEXT: text('できました') }),
        block('akey_sound'),
        block('akey_clipboard_set', { TEXT: text('') }),
        block('akey_lock'),
      ],
    },
    {
      kind: 'category', name: 'キー入力', categorystyle: 'input_category', contents: [
        block('akey_keys', { KEYS: keyCombo('cmd+c') }),
        block('akey_type', { TEXT: text('Hello') }),
        block('akey_click'),
      ],
    },
    {
      kind: 'category', name: 'LED・画面', categorystyle: 'device_category', contents: [
        block('akey_led', { COLOR: colour('#34c759') }),
        block('akey_led_off'),
        label('画面付きの AKey'),
        block('akey_display_text', { TEXT: text('Hello') }),
        block('akey_display_icon', { LABEL: text(''), COLOR: colour('#34c759') }),
        block('akey_timer', { SECONDS: num(25), LABEL: text('集中') }, { fields: { UNIT: 'min' } }),
        block('akey_display_clear'),
      ],
    },
    {
      kind: 'category', name: '制御', categorystyle: 'control_category', contents: [
        block('akey_wait', { SECONDS: num(1) }),
        block('controls_repeat_ext', { TIMES: num(3) }),
        block('akey_forever'),
        block('controls_if'),
        block('controls_if', null, { extraState: { hasElse: true } }),
        block('akey_wait_until'),
        block('controls_whileUntil'),
        block('akey_toggle'),
        block('akey_stop'),
      ],
    },
    {
      kind: 'category', name: '調べる', categorystyle: 'sensing_category', contents: [
        block('akey_is_key_down'),
        block('akey_is_led_on'),
        block('akey_is_connected'),
        block('akey_front_app'),
        block('akey_now'),
        block('akey_message_value'),
        block('akey_clipboard'),
        block('akey_battery'),
        block('akey_volume_level'),
      ],
    },
    {
      kind: 'category', name: '演算', categorystyle: 'operator_category', contents: [
        block('math_arithmetic', { A: num(1), B: num(1) }),
        block('math_random_int', { FROM: num(1), TO: num(10) }),
        block('math_modulo', { DIVIDEND: num(10), DIVISOR: num(3) }),
        block('logic_compare', { A: num(0), B: num(0) }),
        block('logic_operation'),
        block('logic_negate'),
        block('logic_boolean'),
        block('akey_join', { A: text('りんご'), B: text('バナナ') }),
        block('text_length', { VALUE: text('abc') }),
        block('akey_text_contains', { TEXT: text('りんご'), PART: text('ご') }),
        block('math_number'),
        block('text'),
        block('akey_colour'),
      ],
    },
    { kind: 'category', name: '変数', categorystyle: 'variable_category', custom: 'VARIABLE' },
    { kind: 'category', name: '自作', categorystyle: 'procedure_category', custom: 'PROCEDURE' },
  ],
};

// ---------------------------------------------------------------------------
// エディタ本体と Flutter との橋渡し
// ---------------------------------------------------------------------------
let ws = null;
let loading = false;
let changeTimer = null;
let highlighted = [];

function post(msg) {
  try {
    window.AKeyBridge.postMessage(JSON.stringify(msg));
  } catch (e) {
    console.log('[akey] bridge unavailable', msg);
  }
}

window.addEventListener('error', (e) => {
  // file:// では他のスクリプトの例外が "Script error." としか見えないので、それは送らない
  if (e.message && e.message !== 'Script error.') post({ type: 'error', message: String(e.message) });
});

// ブロックは自由に置かず、スクリプトを縦 1 列に並べる
function arrange() {
  if (!ws) return;
  Blockly.Events.setGroup(true);
  try {
    ws.cleanUp();
    // 左上に余白をあける（きっかけブロックの丸い頭が切れないように）
    for (const b of ws.getTopBlocks(true)) {
      const xy = b.getRelativeToSurfaceXY();
      b.moveBy(20 - xy.x, 28);
    }
  } finally {
    Blockly.Events.setGroup(false);
  }
}

function scheduleChange() {
  clearTimeout(changeTimer);
  changeTimer = setTimeout(() => {
    post({ type: 'change', state: Blockly.serialization.workspaces.save(ws) });
  }, 250);
}

function onWorkspaceEvent(e) {
  if (loading) return;
  if (e.type === Blockly.Events.CLICK && e.targetType === 'block' && e.blockId) {
    const b = ws.getBlockById(e.blockId);
    const root = b && b.getRootBlock();
    if (root && AKEY_HATS.has(root.type)) post({ type: 'run', id: root.id });
    return;
  }
  if (e.type === Blockly.Events.BLOCK_DRAG && !e.isStart) {
    setTimeout(arrange, 0);
    return;
  }
  if (e.isUiEvent) return;
  scheduleChange();
}

function setGlow(id, on) {
  const b = ws.getBlockById(id);
  const root = b && b.getSvgRoot && b.getSvgRoot();
  if (!root) return;
  // 子ブロックまで光らないよう、そのブロック自身の形（直下の path）だけに付ける
  const path = root.querySelector(':scope > .blocklyPath');
  if (path) path.classList.toggle('akeyRunning', on);
}

function setList(name, values) {
  let list = document.getElementById('akey-list-' + name);
  if (!list) {
    list = document.createElement('datalist');
    list.id = 'akey-list-' + name;
    document.body.appendChild(list);
  }
  list.replaceChildren(...values.map((v) => Object.assign(document.createElement('option'), { value: v })));
}

function akeyBoot() {
  Blockly.registry.register(Blockly.registry.Type.TOOLBOX_ITEM, Blockly.ToolboxCategory.registrationName, AkeyCategory, true);
  defineAkeyBlocks();
  const dark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
  document.body.classList.toggle('dark', !!dark);
  ws = Blockly.inject('ws', {
    toolbox: AKEY_TOOLBOX,
    renderer: 'zelos',
    theme: makeTheme(dark),
    sounds: false,
    trashcan: true,
    grid: { spacing: 24, length: 2, colour: dark ? '#33343a' : '#e3e4ea', snap: false },
    zoom: { controls: true, wheel: false, startScale: 0.8, maxScale: 1.6, minScale: 0.4, scaleSpeed: 1.15, pinch: true },
    move: { scrollbars: { horizontal: false, vertical: true }, drag: true, wheel: true },
  });
  ws.addChangeListener(onWorkspaceEvent);
  post({ type: 'ready', version: Blockly.VERSION });
}

window.akey = {
  load(state) {
    loading = true;
    try {
      Blockly.serialization.workspaces.load(state || {}, ws);
      arrange();
    } catch (e) {
      post({ type: 'error', message: 'load: ' + e });
    } finally {
      // load で出るイベントの後に戻す
      setTimeout(() => { loading = false; }, 0);
    }
  },
  /**
   * 例（テンプレート）を足す。template = {blocks: [一番上のブロック…], variables: ['名前', …]}
   * ブロックの中の変数は {"VAR": {"name": "名前"}} で指定する（既にあればそれを使う）
   */
  append(template) {
    try {
      const map = ws.getVariableMap();
      for (const name of template.variables || []) {
        if (!map.getVariable(name)) map.createVariable(name);
      }
      const resolve = (node) => {
        if (Array.isArray(node)) return node.forEach(resolve);
        if (!node || typeof node !== 'object') return;
        if (node.fields && node.fields.VAR && node.fields.VAR.name && !node.fields.VAR.id) {
          node.fields.VAR = { id: map.getVariable(node.fields.VAR.name).getId() };
        }
        Object.values(node).forEach(resolve);
      };
      resolve(template.blocks);
      let first = null;
      Blockly.Events.setGroup(true);
      for (const b of template.blocks) {
        const added = Blockly.serialization.blocks.append(b, ws);
        first = first || added;
      }
      Blockly.Events.setGroup(false);
      arrange();
      if (first) {
        ws.centerOnBlock(first.id);
        first.select();
      }
      // Blockly のイベントは requestAnimationFrame で配られ、画面が描かれていないと止まるので、保存は直接知らせる
      scheduleChange();
    } catch (e) {
      post({ type: 'error', message: 'append: ' + e });
    }
  },
  setDark(dark) {
    document.body.classList.toggle('dark', !!dark);
    ws.setTheme(makeTheme(dark));
  },
  setApps(names) {
    setList('apps', names || []);
  },
  setShortcuts(names) {
    setList('shortcuts', names || []);
  },
  // 実行中のブロックを Scratch のように黄色く縁取る（ids に無いものは消す）
  setRunning(ids) {
    for (const id of highlighted) {
      if (!ids.includes(id)) setGlow(id, false);
    }
    for (const id of ids) setGlow(id, true);
    highlighted = ids.filter((id) => ws.getBlockById(id));
  },
  setWarning(id, text) {
    const b = ws.getBlockById(id);
    if (b) b.setWarningText(text || null);
  },
  clearWarnings() {
    for (const b of ws.getAllBlocks(false)) b.setWarningText(null);
  },
};
