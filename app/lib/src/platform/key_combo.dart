// キー入力アクションの指定（"cmd+shift+4" / "enter" など）を解釈し、
// ネイティブ側（MainFlutterWindow.swift の InputHandler）に渡す引数を作る。

import 'platform_adapter.dart';

enum KeyModifier {
  command('⌘'),
  shift('⇧'),
  option('⌥'),
  control('⌃');

  const KeyModifier(this.symbol);
  final String symbol;
}

class KeyCombo {
  const KeyCombo({required this.key, this.modifiers = const {}, this.keyCode});

  /// 表示用のキー名（"C", "Enter" など）
  final String key;

  /// 特殊キーは key code で送る。null なら [key] の文字を keystroke で送る。
  final int? keyCode;
  final Set<KeyModifier> modifiers;

  static const _modifierNames = {
    'cmd': KeyModifier.command,
    'command': KeyModifier.command,
    '⌘': KeyModifier.command,
    'shift': KeyModifier.shift,
    '⇧': KeyModifier.shift,
    'opt': KeyModifier.option,
    'option': KeyModifier.option,
    'alt': KeyModifier.option,
    '⌥': KeyModifier.option,
    'ctrl': KeyModifier.control,
    'control': KeyModifier.control,
    '⌃': KeyModifier.control,
  };

  /// 特殊キー名 → (表示名, macOS の key code)
  static const _specialKeys = <String, (String, int)>{
    'enter': ('Enter', 36),
    'return': ('Enter', 36),
    'tab': ('Tab', 48),
    'space': ('Space', 49),
    'delete': ('Delete', 51),
    'backspace': ('Delete', 51),
    'forwarddelete': ('Forward Delete', 117),
    'esc': ('Esc', 53),
    'escape': ('Esc', 53),
    'left': ('←', 123),
    'right': ('→', 124),
    'down': ('↓', 125),
    'up': ('↑', 126),
    'home': ('Home', 115),
    'end': ('End', 119),
    'pageup': ('Page Up', 116),
    'pagedown': ('Page Down', 121),
    'f1': ('F1', 122),
    'f2': ('F2', 120),
    'f3': ('F3', 99),
    'f4': ('F4', 118),
    'f5': ('F5', 96),
    'f6': ('F6', 97),
    'f7': ('F7', 98),
    'f8': ('F8', 100),
    'f9': ('F9', 101),
    'f10': ('F10', 109),
    'f11': ('F11', 103),
    'f12': ('F12', 111),
  };

  /// "cmd+c" / "Cmd + Shift + 4" / "enter" などを解釈する。不正なら [ActionFailure]。
  static KeyCombo parse(String spec) {
    final text = spec.trim();
    if (text.isEmpty) throw ActionFailure('キーが指定されていません');
    // "cmd++" のように + 自体を押す指定を許す
    final parts = text.endsWith('++')
        ? [...text.substring(0, text.length - 2).split('+'), '+']
        : text.split('+');
    final mods = <KeyModifier>{};
    for (final p in parts.sublist(0, parts.length - 1)) {
      final m = _modifierNames[p.trim().toLowerCase()];
      if (m == null) throw ActionFailure('不明な修飾キー: ${p.trim()}（cmd / shift / option / ctrl）');
      mods.add(m);
    }
    final last = parts.last.trim();
    if (last.isEmpty) throw ActionFailure('キーが指定されていません');
    final special = _specialKeys[last.toLowerCase()];
    if (special != null) return KeyCombo(key: special.$1, keyCode: special.$2, modifiers: mods);
    if (last.runes.length != 1) {
      throw ActionFailure('不明なキー: $last（1 文字か enter / tab / esc / up / f1 など）');
    }
    return KeyCombo(key: last.toUpperCase(), modifiers: mods);
  }

  /// "⌘⇧4" のような表示
  String get label =>
      [for (final m in KeyModifier.values) if (modifiers.contains(m)) m.symbol].join() + key;

  /// MethodChannel "akey/input" の key に渡す引数
  Map<String, Object> toChannelArgs() => {
        if (keyCode != null) 'keyCode': keyCode! else 'char': key.toLowerCase(),
        'modifiers': [for (final m in KeyModifier.values) if (modifiers.contains(m)) m.name],
      };
}
