// ブロックで組んだプログラム（Blockly の JSON 形式）を読むための薄いラッパーと、
// 以前の「レシピ」設定（version 1 / 2）からの変換。
//
// JSON の形（Blockly.serialization.workspaces.save の出力）:
//   {"blocks": {"blocks": [<一番上のブロック>, ...]}, "variables": [{"name": "回数", "id": "..."}]}
//   ブロック: {"type", "id", "fields": {...}, "inputs": {"名前": {"block" | "shadow": ブロック}}, "next": {"block": ブロック}, "extraState": ...}

import 'dart:convert';

import '../core/settings.dart';
import '../protocol/akey_protocol.dart';

class ProgramBlock {
  ProgramBlock(this.json);

  final Map<String, dynamic> json;

  String get type => json['type'] as String? ?? '';
  String get id => json['id'] as String? ?? '';

  Object? field(String name) {
    final f = json['fields'];
    return f is Map ? f[name] : null;
  }

  String fieldText(String name, [String fallback = '']) {
    final v = field(name);
    return v == null ? fallback : '$v';
  }

  /// 変数の欄（{"id": "..."}）
  String? fieldVariableId(String name) {
    final v = field(name);
    return v is Map ? v['id'] as String? : null;
  }

  /// 入力に入っているブロック。上に置かれたブロックが無ければ影（初期値）のブロック
  ProgramBlock? input(String name) {
    final inputs = json['inputs'];
    if (inputs is! Map) return null;
    final slot = inputs[name];
    if (slot is! Map) return null;
    final b = slot['block'] ?? slot['shadow'];
    return b is Map<String, dynamic> ? ProgramBlock(b) : null;
  }

  ProgramBlock? get next {
    final n = json['next'];
    if (n is! Map) return null;
    final b = n['block'];
    return b is Map<String, dynamic> ? ProgramBlock(b) : null;
  }

  Map<String, dynamic> get extraState {
    final e = json['extraState'];
    return e is Map<String, dynamic> ? e : const {};
  }

  /// このブロックと、その中・下にあるすべてのブロック
  Iterable<ProgramBlock> get descendants sync* {
    yield this;
    final inputs = json['inputs'];
    if (inputs is Map) {
      for (final slot in inputs.values) {
        if (slot is! Map) continue;
        final b = slot['block'] ?? slot['shadow'];
        if (b is Map<String, dynamic>) yield* ProgramBlock(b).descendants;
      }
    }
    final n = next;
    if (n != null) yield* n.descendants;
  }
}

class Program {
  Program(this.state);

  /// Blockly の JSON
  final Map<String, dynamic> state;

  static Program empty() => Program({});

  List<ProgramBlock> get topBlocks {
    final blocks = state['blocks'];
    if (blocks is! Map) return const [];
    final list = blocks['blocks'];
    if (list is! List) return const [];
    return [for (final b in list) if (b is Map<String, dynamic>) ProgramBlock(b)];
  }

  /// 変数の id → 名前
  Map<String, String> get variableNames {
    final vars = state['variables'];
    if (vars is! List) return const {};
    return {
      for (final v in vars)
        if (v is Map && v['id'] is String && v['name'] is String) v['id'] as String: v['name'] as String,
    };
  }

  Iterable<ProgramBlock> get allBlocks => topBlocks.expand((b) => b.descendants);

  bool uses(Set<String> types) => allBlocks.any((b) => types.contains(b.type));

  ProgramBlock? findTop(String id) {
    for (final b in topBlocks) {
      if (b.id == id) return b;
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// レシピ（version 1 / 2 の設定）→ ブロック
// ---------------------------------------------------------------------------

/// LED・アイコンの色のドロップダウンにある色（それ以外の色は文字のブロックで入れる）
const blockSwatches = {
  '#ff3b30', '#ff9500', '#ffcc00', '#34c759', '#5ac8fa', '#007aff', '#af52de', '#ff2d55', '#ffffff',
};

class _Ids {
  int _n = 0;
  String next() => 'm${(_n++).toRadixString(36)}';
}

Map<String, dynamic> _text(String t) => {'shadow': {'type': 'akey_text', 'fields': {'TEXT': t}}};

Map<String, dynamic> _appName(String n) => {'shadow': {'type': 'akey_app_name', 'fields': {'NAME': n}}};

Map<String, dynamic> _keyCombo(String k) => {'shadow': {'type': 'akey_key_combo', 'fields': {'KEYS': k}}};

Map<String, dynamic> _num(num n) => {'shadow': {'type': 'math_number', 'fields': {'NUM': n}}};

Map<String, dynamic> _colour(String hex) {
  final h = hex.toLowerCase();
  return blockSwatches.contains(h)
      ? {'shadow': {'type': 'akey_colour', 'fields': {'COLOUR': h}}}
      : _text(h);
}

Map<String, dynamic> _block(_Ids ids, String type, {Map<String, Object?>? fields, Map<String, Object?>? inputs}) => {
      'type': type,
      'id': ids.next(),
      if (fields != null) 'fields': fields,
      if (inputs != null) 'inputs': inputs,
    };

/// ブロックを next でつなぐ。先頭を返す（空なら null）
Map<String, dynamic>? _chain(List<Map<String, dynamic>> blocks) {
  for (var i = blocks.length - 2; i >= 0; i--) {
    blocks[i]['next'] = {'block': blocks[i + 1]};
  }
  return blocks.isEmpty ? null : blocks.first;
}

Map<String, dynamic>? _blockForAction(_Ids ids, ActionConfig a) {
  final v = a.value;
  switch (a.type) {
    case ActionType.none:
    case ActionType.toggle:
    // 以下は古い設定（v1/v2）には存在しない
    case ActionType.shortcut:
    case ActionType.notify:
    case ActionType.say:
    case ActionType.sound:
    case ActionType.clipboard:
    case ActionType.lockScreen:
      return null;
    case ActionType.launchApp:
      return _block(ids, 'akey_open_app', inputs: {'APP': _appName(v)});
    case ActionType.openUrl:
      return _block(ids, 'akey_open_url', inputs: {'URL': _text(v)});
    case ActionType.mediaPlayPause:
      return _block(ids, 'akey_media', fields: {'PLAYER': v == 'Spotify' ? 'Spotify' : 'Music'});
    case ActionType.keystroke:
      return _block(ids, 'akey_keys', inputs: {'KEYS': _keyCombo(v)});
    case ActionType.typeText:
      return _block(ids, 'akey_type', inputs: {'TEXT': _text(v)});
    case ActionType.mouseClick:
      return _block(ids, 'akey_click', fields: {'BUTTON': MouseClick.fromId(v).id});
    case ActionType.volume:
      final op = VolumeOp.parse(v);
      return op.kind == 'set'
          ? _block(ids, 'akey_volume_set', inputs: {'LEVEL': _num(op.level)})
          : _block(ids, 'akey_volume', fields: {'OP': op.kind});
    case ActionType.httpRequest:
      final r = HttpRequestSpec.parse(v);
      return _block(ids, 'akey_http', fields: {'METHOD': r.method}, inputs: {'URL': _text(r.url), 'BODY': _text(r.body)});
    case ActionType.wait:
      return _block(ids, 'akey_wait', inputs: {'SECONDS': _num(waitMs(v) / 1000)});
    case ActionType.led:
      final s = ledStateOf(v);
      return s.isOff
          ? _block(ids, 'akey_led_off')
          : _block(ids, 'akey_led', fields: {'MODE': s.mode.wireName}, inputs: {'COLOR': _colour(s.colorHex)});
    case ActionType.display:
      return v.isEmpty
          ? _block(ids, 'akey_display_clear')
          : _block(ids, 'akey_display_text', inputs: {'TEXT': _text(v)});
    case ActionType.displayIcon:
      final c = displayIconOf(v);
      return _block(ids, 'akey_display_icon',
          fields: {'ICON': (c.icon ?? DisplayIcon.check).id}, inputs: {'LABEL': _text(c.text), 'COLOR': _colour(c.fg)});
    case ActionType.timer:
      final c = timerOf(v);
      final minutes = c.timerSeconds % 60 == 0;
      return _block(ids, 'akey_timer',
          fields: {'UNIT': minutes ? 'min' : 'sec'},
          inputs: {'SECONDS': _num(minutes ? c.timerSeconds ~/ 60 : c.timerSeconds), 'LABEL': _text(c.text)});
  }
}

/// ジェスチャーごとのレシピを、「AKey が〜されたとき」から始まるスクリプトに変換する。
/// 「交互に切り替え」の区切りは、上側を 1 回目・下側を 2 回目とする「交互に」ブロックにする。
Map<String, dynamic> programFromRecipes(Map<ButtonEventType, Recipe> recipes) {
  final ids = _Ids();
  final tops = <Map<String, dynamic>>[];
  var y = 0;
  for (final g in ButtonEventType.gestures) {
    final recipe = recipes[g] ?? const [];
    if (recipe.isEmpty) continue;
    List<Map<String, dynamic>> blocksOf(Iterable<ActionConfig> actions) =>
        [for (final a in actions) ?_blockForAction(ids, a)];

    final t = recipe.indexWhere((a) => a.type == ActionType.toggle);
    final List<Map<String, dynamic>> body;
    if (t < 0) {
      body = blocksOf(recipe);
    } else {
      final first = _chain(blocksOf(recipe.take(t)));
      final second = _chain(blocksOf(recipe.skip(t + 1)));
      body = [
        _block(ids, 'akey_toggle', inputs: {
          if (first != null) 'A': {'block': first},
          if (second != null) 'B': {'block': second},
        }),
      ];
    }
    final hat = _block(ids, 'akey_when_gesture', fields: {'GESTURE': g.wireName});
    final first = _chain(body);
    if (first != null) hat['next'] = {'block': first};
    hat['x'] = 24;
    hat['y'] = y;
    y += 120 + 60 * body.length;
    tops.add(hat);
  }
  return {
    'blocks': {'languageVersion': 0, 'blocks': tops},
  };
}

/// 以前の既定のレシピ（version 1 で書かれていないジェスチャーはこれになる）
const Map<ButtonEventType, Recipe> defaultRecipes = {
  ButtonEventType.click: [ActionConfig(type: ActionType.launchApp, value: 'Calculator')],
  ButtonEventType.doubleClick: [ActionConfig(type: ActionType.openUrl, value: 'https://www.google.com')],
  ButtonEventType.longPress: [ActionConfig(type: ActionType.mediaPlayPause, value: 'Music')],
};

/// 新しく使い始めたときのプログラム
Map<String, dynamic> defaultProgram() => programFromRecipes(defaultRecipes);

/// 以前の設定（version 1 / 2）からレシピを読む
Map<ButtonEventType, Recipe> legacyRecipesFromJson(Map<String, dynamic> json) {
  final raw = json['recipes'];
  final legacy = json['assignments']; // version 1: ジェスチャーごとにアクション 1 つ
  final recipes = <ButtonEventType, Recipe>{};
  for (final g in ButtonEventType.gestures) {
    if (raw is Map && raw[g.wireName] is List) {
      recipes[g] = [
        for (final a in raw[g.wireName] as List)
          if (ActionConfig.fromJson(a).type != ActionType.none) ActionConfig.fromJson(a),
      ];
    } else if (legacy is Map && legacy.containsKey(g.wireName)) {
      final a = ActionConfig.fromJson(legacy[g.wireName]);
      recipes[g] = a.type == ActionType.none ? [] : [a];
    } else {
      recipes[g] = [...defaultRecipes[g]!];
    }
  }
  return recipes;
}

/// 古い形のブロックを今の形に直す（何度呼んでも同じ結果になる）。
/// - 文字の欄の影（初期値）を、引用符の無い akey_text にする
/// - 「開く」のアプリ名・「キーを押す」の欄を、候補つき・記録つきの欄にする
Map<String, dynamic> upgradeProgram(Map<String, dynamic> state) {
  void visit(Object? node, {String? parentType, String? inputName}) {
    if (node is List) {
      for (final n in node) {
        visit(n);
      }
      return;
    }
    if (node is! Map) return;
    final type = node['type'];
    // 単位の欄が無い古いタイマーは秒（Blockly は欄が無いと先頭の「分」にしてしまう）
    if (type == 'akey_timer') {
      final fields = node['fields'];
      if (fields is! Map) {
        node['fields'] = {'UNIT': 'sec'};
      } else if (!fields.containsKey('UNIT')) {
        fields['UNIT'] = 'sec';
      }
    }
    final inputs = node['inputs'];
    if (inputs is Map) {
      for (final e in inputs.entries) {
        final slot = e.value;
        if (slot is! Map) continue;
        final shadow = slot['shadow'];
        if (shadow is Map && shadow['type'] == 'text') {
          final t = (shadow['fields'] is Map ? shadow['fields']['TEXT'] : null) ?? '';
          if (type == 'akey_open_app' && e.key == 'APP') {
            shadow['type'] = 'akey_app_name';
            shadow['fields'] = {'NAME': t};
          } else if (type == 'akey_keys' && e.key == 'KEYS') {
            shadow['type'] = 'akey_key_combo';
            shadow['fields'] = {'KEYS': t};
          } else {
            shadow['type'] = 'akey_text';
          }
        }
        visit(slot['shadow']);
        visit(slot['block']);
      }
    }
    final next = node['next'];
    if (next is Map) visit(next['block']);
  }

  final blocks = state['blocks'];
  if (blocks is Map) visit(blocks['blocks']);
  return state;
}

/// JSON のディープコピー
Map<String, dynamic> cloneJson(Map<String, dynamic> m) => jsonDecode(jsonEncode(m)) as Map<String, dynamic>;
