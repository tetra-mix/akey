// アクション画面: ジェスチャーごとに「レシピ」（上から順に実行するブロックの並び）を組み立てる。
// スマホでも使えるよう、1 列のレイアウト・ボトムシートのパレット・ドラッグ用の取っ手で作る。

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/settings.dart';
import '../platform/key_combo.dart';
import '../platform/platform_adapter.dart';
import '../protocol/akey_protocol.dart';
import 'display_preview.dart';
import 'home_shell.dart';

/// ブロックの分類（色とパレットの見出し）
enum BlockCategory {
  app('アプリ・Web', Icons.apps, Color(0xFF3B82F6)),
  input('キーボード・マウス', Icons.keyboard, Color(0xFF8B5CF6)),
  device('AKey', Icons.lightbulb, Color(0xFFF59E0B)),
  control('流れ', Icons.hourglass_bottom, Color(0xFF64748B));

  const BlockCategory(this.label, this.icon, this.color);
  final String label;
  final IconData icon;
  final Color color;
}

extension BlockInfo on ActionType {
  BlockCategory get category => switch (this) {
        ActionType.launchApp ||
        ActionType.openUrl ||
        ActionType.mediaPlayPause ||
        ActionType.volume ||
        ActionType.httpRequest =>
          BlockCategory.app,
        ActionType.keystroke || ActionType.typeText || ActionType.mouseClick => BlockCategory.input,
        ActionType.led || ActionType.display || ActionType.displayIcon || ActionType.timer => BlockCategory.device,
        ActionType.none || ActionType.wait || ActionType.toggle => BlockCategory.control,
      };

  IconData get icon => switch (this) {
        ActionType.none => Icons.block,
        ActionType.launchApp => Icons.open_in_new,
        ActionType.openUrl => Icons.link,
        ActionType.mediaPlayPause => Icons.play_circle_outline,
        ActionType.keystroke => Icons.keyboard_command_key,
        ActionType.typeText => Icons.text_fields,
        ActionType.mouseClick => Icons.mouse,
        ActionType.wait => Icons.timer_outlined,
        ActionType.led => Icons.lightbulb_outline,
        ActionType.display => Icons.crop_square,
        ActionType.volume => Icons.volume_up,
        ActionType.httpRequest => Icons.http,
        ActionType.toggle => Icons.swap_vert,
        ActionType.displayIcon => Icons.emoji_symbols,
        ActionType.timer => Icons.av_timer,
      };

  /// 新しく追加したときの初期値
  String get defaultValue => switch (this) {
        ActionType.none || ActionType.launchApp || ActionType.typeText || ActionType.toggle => '',
        ActionType.volume => 'toggleMute',
        ActionType.httpRequest => const HttpRequestSpec().value,
        ActionType.displayIcon => displayIconValue(icon: DisplayIcon.check, color: '#00e676', label: '完了'),
        ActionType.timer => timerValue(seconds: 300, label: '休憩'),
        ActionType.openUrl => 'https://',
        ActionType.mediaPlayPause => 'Music',
        ActionType.keystroke => 'cmd+c',
        ActionType.mouseClick => 'left',
        ActionType.wait => '500',
        ActionType.led => 'blink:#00c8ff',
        ActionType.display => 'Hello',
      };
}

IconData gestureIcon(ButtonEventType g) => switch (g) {
      ButtonEventType.doubleClick => Icons.ads_click,
      ButtonEventType.longPress => Icons.touch_app,
      _ => Icons.radio_button_checked,
    };

class ActionsPage extends StatefulWidget {
  const ActionsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage> {
  List<String> _apps = const [];
  ButtonEventType _gesture = ButtonEventType.click;

  @override
  void initState() {
    super.initState();
    widget.controller.platform.listApplications().then((apps) {
      if (mounted) setState(() => _apps = apps);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return PageScaffold(
      title: 'アクション',
      subtitle: 'キーの操作ごとに、上から順に実行するブロックを並べます。変更はすぐに保存されます。',
      children: [
        _InputPermissionBanner(controller: c),
        ListenableBuilder(
          listenable: c,
          builder: (context, _) => SegmentedButton<ButtonEventType>(
            showSelectedIcon: false,
            segments: [
              for (final g in ButtonEventType.gestures)
                ButtonSegment(
                  value: g,
                  icon: Icon(gestureIcon(g)),
                  label: Text('${g.label}  ${c.settings.recipes[g]?.length ?? 0}'),
                ),
            ],
            selected: {_gesture},
            onSelectionChanged: (s) => setState(() => _gesture = s.first),
          ),
        ),
        const SizedBox(height: 16),
        _RecipeEditor(key: ValueKey(_gesture), controller: c, gesture: _gesture, apps: _apps),
        const SizedBox(height: 8),
        Text(
          'LED を「次の押下で消灯」にしているときは、キー操作は通知の確認として扱われ、レシピは実行されません。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// 1 つのジェスチャーのレシピを編集する
class _RecipeEditor extends StatefulWidget {
  const _RecipeEditor({super.key, required this.controller, required this.gesture, required this.apps});

  final AppController controller;
  final ButtonEventType gesture;
  final List<String> apps;

  @override
  State<_RecipeEditor> createState() => _RecipeEditorState();
}

class _Step {
  _Step(this.id, this.action);
  final int id;
  ActionConfig action;
}

class _RecipeEditorState extends State<_RecipeEditor> {
  late List<_Step> _steps;
  int _nextId = 0;
  Timer? _saveTimer;
  int? _runningIndex;

  @override
  void initState() {
    super.initState();
    _steps = [for (final a in widget.controller.settings.recipes[widget.gesture] ?? const []) _Step(_nextId++, a)];
  }

  @override
  void dispose() {
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      _saveNow();
    }
    super.dispose();
  }

  Recipe get _recipe => [for (final s in _steps) s.action];

  /// 文字入力のたびに書き込まないよう、少し待ってから保存する
  void _changed({bool immediate = false}) {
    setState(() {});
    _saveTimer?.cancel();
    if (immediate) {
      _saveNow();
    } else {
      _saveTimer = Timer(const Duration(milliseconds: 400), _saveNow);
    }
  }

  void _saveNow() => widget.controller.setRecipe(widget.gesture, _recipe);

  Future<void> _addBlock() async {
    final type = await showModalBottomSheet<ActionType>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _BlockPalette(
        supported: widget.controller.platform.supportedActions,
        hasToggle: _steps.any((s) => s.action.type == ActionType.toggle),
      ),
    );
    if (type == null) return;
    _steps.add(_Step(_nextId++, ActionConfig(type: type, value: type.defaultValue)));
    _changed(immediate: true);
  }

  Future<void> _runAll() async {
    final engine = widget.controller.actions;
    try {
      for (final i in engine.stepsToRun(_recipe, widget.gesture.wireName)) {
        setState(() => _runningIndex = i);
        await engine.run(_steps[i].action);
      }
    } catch (e) {
      if (mounted) showSnack(context, '${_runningIndex! + 1} 番目で止まりました: $e', error: true);
    } finally {
      if (mounted) setState(() => _runningIndex = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final running = _runningIndex != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Icon(gestureIcon(widget.gesture), color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text('${widget.gesture.label}したとき', style: theme.textTheme.titleMedium),
          ),
          FilledButton.tonalIcon(
            onPressed: _steps.isEmpty || running ? null : _runAll,
            icon: running
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.play_arrow),
            label: const Text('試す'),
          ),
        ]),
        const SizedBox(height: 12),
        if (_steps.isEmpty)
          _EmptyRecipe(onAdd: _addBlock)
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: _steps.length,
            onReorder: (from, to) {
              if (to > from) to--;
              _steps.insert(to, _steps.removeAt(from));
              _changed(immediate: true);
            },
            itemBuilder: (context, i) {
              final step = _steps[i];
              return _StepCard(
                key: ValueKey(step.id),
                index: i,
                action: step.action,
                apps: widget.apps,
                active: _runningIndex == i,
                supported: widget.controller.platform.supportedActions.contains(step.action.type),
                toggleNextSecond: widget.controller.actions.nextIsSecond(widget.gesture.wireName),
                onChanged: (a) {
                  step.action = a;
                  _changed();
                },
                onDelete: () {
                  _steps.removeAt(i);
                  _changed(immediate: true);
                },
              );
            },
          ),
        if (_steps.isNotEmpty) ...[
          const SizedBox(height: 4),
          Center(
            child: OutlinedButton.icon(
              onPressed: _addBlock,
              icon: const Icon(Icons.add),
              label: const Text('ブロックを追加'),
            ),
          ),
        ],
      ],
    );
  }
}

class _EmptyRecipe extends StatelessWidget {
  const _EmptyRecipe({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onAdd,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.colorScheme.outlineVariant, width: 1.5),
        ),
        child: Column(children: [
          Icon(Icons.add_circle_outline, size: 36, color: theme.colorScheme.primary),
          const SizedBox(height: 8),
          Text('まだ何もしません', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text('タップしてブロックを追加', style: theme.textTheme.bodySmall),
        ]),
      ),
    );
  }
}

/// ブロックを選ぶパレット（ボトムシート）
class _BlockPalette extends StatelessWidget {
  const _BlockPalette({required this.supported, required this.hasToggle});

  final Set<ActionType> supported;

  /// 「交互に切り替え」は 1 つのレシピに 1 つまで
  final bool hasToggle;

  String _note(ActionType t) {
    if (!supported.contains(t)) return '（この OS では使えません）';
    if (t == ActionType.toggle && hasToggle) return '（追加済み）';
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('ブロックを追加', style: theme.textTheme.titleLarge),
            for (final cat in BlockCategory.values) ...[
              const SizedBox(height: 16),
              Row(children: [
                Icon(cat.icon, size: 18, color: cat.color),
                const SizedBox(width: 6),
                Text(cat.label, style: theme.textTheme.labelLarge),
              ]),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in ActionType.values)
                    if (t != ActionType.none && t.category == cat)
                      ActionChip(
                        avatar: Icon(t.icon, size: 18, color: supported.contains(t) ? cat.color : null),
                        label: Text('${t.label}${_note(t)}'),
                        onPressed: _note(t).isEmpty ? () => Navigator.pop(context, t) : null,
                      ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// レシピの 1 ブロック
class _StepCard extends StatefulWidget {
  const _StepCard({
    super.key,
    required this.index,
    required this.action,
    required this.apps,
    required this.active,
    required this.supported,
    required this.toggleNextSecond,
    required this.onChanged,
    required this.onDelete,
  });

  final int index;
  final ActionConfig action;
  final List<String> apps;
  final bool active;
  final bool supported;
  final bool toggleNextSecond;
  final ValueChanged<ActionConfig> onChanged;
  final VoidCallback onDelete;

  @override
  State<_StepCard> createState() => _StepCardState();
}

class _StepCardState extends State<_StepCard> {
  late final TextEditingController _text = TextEditingController(text: widget.action.value);

  ActionType get _type => widget.action.type;
  String get _value => widget.action.value;

  void _set(String v) => widget.onChanged(ActionConfig(type: _type, value: v));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = _type.category.color;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: widget.active ? color : theme.colorScheme.outlineVariant,
            width: widget.active ? 2 : 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(9)),
                  child: Icon(_type.icon, color: Colors.white, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.supported ? _type.label : '${_type.label}（この OS では使えません）',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: '削除',
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: widget.onDelete,
                ),
                ReorderableDragStartListener(
                  index: widget.index,
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(Icons.drag_indicator),
                  ),
                ),
              ]),
              if (_hasEditor) ...[
                const SizedBox(height: 10),
                Padding(padding: const EdgeInsets.only(right: 8), child: _editor(theme)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  bool get _hasEditor => _type != ActionType.none;

  Widget _editor(ThemeData theme) {
    switch (_type) {
      case ActionType.none:
        return const SizedBox.shrink();
      case ActionType.launchApp:
        return Autocomplete<String>(
          initialValue: TextEditingValue(text: _value),
          optionsBuilder: (v) {
            final q = v.text.toLowerCase();
            if (q.isEmpty) return widget.apps.take(30);
            return widget.apps.where((a) => a.toLowerCase().contains(q)).take(30);
          },
          onSelected: _set,
          fieldViewBuilder: (context, textController, focusNode, onSubmit) => TextField(
            controller: textController,
            focusNode: focusNode,
            decoration: const InputDecoration(labelText: 'アプリ名（例: Safari, Calculator）', isDense: true),
            onChanged: _set,
            onSubmitted: (_) => onSubmit(),
          ),
        );
      case ActionType.openUrl:
        return TextField(
          controller: _text,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: 'URL', isDense: true),
          onChanged: _set,
        );
      case ActionType.mediaPlayPause:
        return SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'Music', label: Text('ミュージック')),
            ButtonSegment(value: 'Spotify', label: Text('Spotify')),
          ],
          selected: {_value == 'Spotify' ? 'Spotify' : 'Music'},
          onSelectionChanged: (s) => _set(s.first),
        );
      case ActionType.keystroke:
        String? preview;
        String? error;
        try {
          preview = KeyCombo.parse(_value).label;
        } on ActionFailure catch (e) {
          error = e.message;
        }
        return TextField(
          controller: _text,
          decoration: InputDecoration(
            labelText: 'キー（例: cmd+c, enter, cmd+shift+4, f5）',
            isDense: true,
            suffixIcon: preview == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Chip(label: Text(preview), visualDensity: VisualDensity.compact),
                  ),
            suffixIconConstraints: const BoxConstraints(),
            errorText: _value.isEmpty ? null : error,
          ),
          onChanged: _set,
        );
      case ActionType.typeText:
        return TextField(
          controller: _text,
          decoration: const InputDecoration(labelText: '入力する文字', isDense: true),
          onChanged: _set,
        );
      case ActionType.mouseClick:
        return SegmentedButton<MouseClick>(
          segments: [for (final c in MouseClick.values) ButtonSegment(value: c, label: Text(c.label))],
          selected: {MouseClick.fromId(_value)},
          onSelectionChanged: (s) => _set(s.first.id),
        );
      case ActionType.wait:
        final ms = waitMs(_value);
        return Row(children: [
          Expanded(
            child: Slider(
              value: ms.clamp(100, 10000).toDouble(),
              min: 100,
              max: 10000,
              divisions: 99,
              onChanged: (v) => _set('${v.round()}'),
            ),
          ),
          SizedBox(width: 64, child: Text('${(ms / 1000).toStringAsFixed(1)} 秒', textAlign: TextAlign.end)),
        ]);
      case ActionType.led:
        return _LedBlockEditor(value: _value, onChanged: _set);
      case ActionType.volume:
        return _VolumeEditor(value: _value, onChanged: _set);
      case ActionType.httpRequest:
        return _HttpEditor(value: _value, onChanged: _set);
      case ActionType.toggle:
        final next = widget.toggleNextSecond ? '下' : '上';
        return Text(
          '押すたびに、このブロックより上と下を交互に実行します（1 回目は上、2 回目は下）。次は「$next」です。',
          style: theme.textTheme.bodySmall,
        );
      case ActionType.displayIcon:
        return _IconBlockEditor(value: _value, onChanged: _set);
      case ActionType.timer:
        return _TimerBlockEditor(value: _value, onChanged: _set);
      case ActionType.display:
        return TextField(
          controller: _text,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(
            labelText: '表示する文字（空にするとステータス表示に戻す）',
            isDense: true,
          ),
          onChanged: _set,
        );
    }
  }
}

const _swatches = ['#ff1744', '#ff9100', '#ffea00', '#00e676', '#00b0ff', '#2979ff', '#d500f9', '#ffffff'];

Color _hexColor(String hex) {
  final rgb = parseHexColor(hex);
  return Color.fromARGB(255, rgb[0], rgb[1], rgb[2]);
}

class _ColorSwatches extends StatelessWidget {
  const _ColorSwatches({required this.selected, required this.onChanged});

  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final outline = Theme.of(context).colorScheme.outline;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final hex in _swatches)
        InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onChanged(hex),
          child: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _hexColor(hex),
              border: Border.all(color: outline, width: selected == hex ? 3 : 1),
            ),
          ),
        ),
    ]);
  }
}

class _VolumeEditor extends StatelessWidget {
  const _VolumeEditor({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  static const _labels = {
    'up': '上げる',
    'down': '下げる',
    'toggleMute': 'ミュート切替',
    'mute': 'ミュート',
    'unmute': '解除',
    'set': '指定',
  };

  @override
  Widget build(BuildContext context) {
    final op = VolumeOp.parse(value);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final k in VolumeOp.kinds)
          ChoiceChip(
            label: Text(_labels[k]!),
            selected: op.kind == k,
            onSelected: (_) => onChanged(VolumeOp(k, op.level).value),
          ),
      ]),
      if (op.kind == 'set')
        Row(children: [
          Expanded(
            child: Slider(
              value: op.level.toDouble(),
              max: 100,
              divisions: 20,
              onChanged: (v) => onChanged(VolumeOp('set', v.round()).value),
            ),
          ),
          SizedBox(width: 48, child: Text('${op.level}%', textAlign: TextAlign.end)),
        ]),
    ]);
  }
}

class _HttpEditor extends StatefulWidget {
  const _HttpEditor({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_HttpEditor> createState() => _HttpEditorState();
}

class _HttpEditorState extends State<_HttpEditor> {
  late HttpRequestSpec _spec = HttpRequestSpec.parse(widget.value);
  late final _url = TextEditingController(text: _spec.url);
  late final _body = TextEditingController(text: _spec.body);

  @override
  void dispose() {
    _url.dispose();
    _body.dispose();
    super.dispose();
  }

  void _update(HttpRequestSpec s) {
    setState(() => _spec = s);
    widget.onChanged(s.value);
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedButton<String>(
        showSelectedIcon: false,
        segments: [for (final m in HttpRequestSpec.methods) ButtonSegment(value: m, label: Text(m))],
        selected: {_spec.method},
        onSelectionChanged: (m) => _update(_spec.copyWith(method: m.first)),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _url,
        keyboardType: TextInputType.url,
        decoration: const InputDecoration(labelText: 'URL（Webhook など）', isDense: true),
        onChanged: (v) => _update(_spec.copyWith(url: v)),
      ),
      if (_spec.method != 'GET') ...[
        const SizedBox(height: 8),
        TextField(
          controller: _body,
          minLines: 1,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: '送る内容（任意。{ で始めると JSON として送ります）',
            isDense: true,
          ),
          onChanged: (v) => _update(_spec.copyWith(body: v)),
        ),
      ],
    ]);
  }
}


class _IconBlockEditor extends StatefulWidget {
  const _IconBlockEditor({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_IconBlockEditor> createState() => _IconBlockEditorState();
}

class _IconBlockEditorState extends State<_IconBlockEditor> {
  late DisplayContent _c = displayIconOf(widget.value);
  late final _label = TextEditingController(text: _c.text);

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _update({DisplayIcon? icon, String? color, String? label}) {
    final v = displayIconValue(icon: icon ?? _c.icon!, color: color ?? _c.fg, label: label ?? _c.text);
    setState(() => _c = displayIconOf(v));
    widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final i in DisplayIcon.values)
          Tooltip(
            message: i.label,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _update(icon: i),
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: _c.icon == i ? scheme.primaryContainer : null,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _c.icon == i ? scheme.primary : scheme.outlineVariant),
                ),
                child: Icon(displayIconData(i), color: _hexColor(_c.fg), size: 22),
              ),
            ),
          ),
      ]),
      const SizedBox(height: 10),
      _ColorSwatches(selected: _c.fg, onChanged: (h) => _update(color: h)),
      const SizedBox(height: 8),
      TextField(
        controller: _label,
        decoration: const InputDecoration(labelText: '下に出す文字（任意・短め）', isDense: true),
        onChanged: (v) => _update(label: v),
      ),
    ]);
  }
}

class _TimerBlockEditor extends StatefulWidget {
  const _TimerBlockEditor({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_TimerBlockEditor> createState() => _TimerBlockEditorState();
}

class _TimerBlockEditorState extends State<_TimerBlockEditor> {
  late DisplayContent _c = timerOf(widget.value);
  late final _label = TextEditingController(text: _c.text);

  static const _presets = [60, 180, 300, 600, 900, 1500, 3000];

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _update({int? seconds, String? label, String? color}) {
    final v = timerValue(seconds: seconds ?? _c.timerSeconds, label: label ?? _c.text, color: color ?? _c.fg);
    setState(() => _c = timerOf(v));
    widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    final minutes = (_c.timerSeconds / 60).clamp(1, 99).round();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final p in _presets)
          ChoiceChip(
            label: Text(formatDuration(p)),
            selected: _c.timerSeconds == p,
            onSelected: (_) => _update(seconds: p),
          ),
      ]),
      Row(children: [
        Expanded(
          child: Slider(
            value: minutes.toDouble(),
            min: 1,
            max: 99,
            divisions: 98,
            onChanged: (v) => _update(seconds: v.round() * 60),
          ),
        ),
        SizedBox(width: 72, child: Text(formatDuration(_c.timerSeconds), textAlign: TextAlign.end)),
      ]),
      _ColorSwatches(selected: _c.fg, onChanged: (h) => _update(color: h)),
      const SizedBox(height: 8),
      TextField(
        controller: _label,
        decoration: const InputDecoration(labelText: 'ラベル（任意。例: 休憩、集中）', isDense: true),
        onChanged: (v) => _update(label: v),
      ),
      const SizedBox(height: 6),
      Text('AKey の画面で残り時間を表示し、終わると画面が点滅します。キーを押すと消えます。',
          style: Theme.of(context).textTheme.bodySmall),
    ]);
  }
}

class _LedBlockEditor extends StatelessWidget {
  const _LedBlockEditor({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  static const _colors = ['#ff0000', '#ff7800', '#ffdc00', '#00ff00', '#00c8ff', '#0000ff', '#aa00ff', '#ffffff'];

  @override
  Widget build(BuildContext context) {
    final s = ledStateOf(value);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<LedMode>(
          showSelectedIcon: false,
          segments: [
            for (final m in [LedMode.solid, LedMode.blink, LedMode.breathe, LedMode.off])
              ButtonSegment(value: m, label: Text(m == LedMode.off ? '消す' : m.label)),
          ],
          selected: {s.mode},
          onSelectionChanged: (m) => onChanged(ledValueOf(
            LedState.fromJson({'mode': m.first.wireName, 'color': s.isOff ? '#00c8ff' : s.colorHex}),
          )),
        ),
        if (!s.isOff) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final hex in _colors)
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => onChanged('${s.mode.wireName}:$hex'),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(int.parse('ff${hex.substring(1)}', radix: 16)),
                    border: Border.all(
                      color: theme.colorScheme.outline,
                      width: s.colorHex == hex ? 3 : 1,
                    ),
                  ),
                ),
              ),
          ]),
        ],
      ],
    );
  }
}

/// キー入力・クリックを割り当てているのに許可が無いとき、許可の手順を出す
class _InputPermissionBanner extends StatefulWidget {
  const _InputPermissionBanner({required this.controller});

  final AppController controller;

  @override
  State<_InputPermissionBanner> createState() => _InputPermissionBannerState();
}

class _InputPermissionBannerState extends State<_InputPermissionBanner> with WidgetsBindingObserver {
  static const _needsPermission = {ActionType.keystroke, ActionType.typeText, ActionType.mouseClick};
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // システム設定から戻ってきたときに確認し直す
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final allowed = await widget.controller.platform.inputAllowed();
    if (mounted) setState(() => _allowed = allowed);
  }

  Future<void> _request() async {
    final platform = widget.controller.platform;
    await platform.inputAllowed(prompt: true);
    await platform.openInputSettings();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final used = c.settings.recipes.values.expand((r) => r).any((a) => _needsPermission.contains(a.type));
        if (_allowed != false || !used) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(children: [
            Icon(Icons.lock_outline, color: scheme.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'キー入力・クリックには「アクセシビリティ」の許可が必要です。'
                '「許可する」を押し、システム設定で akey_companion をオンにしてください。',
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(onPressed: _request, child: const Text('許可する')),
            const SizedBox(width: 8),
            TextButton(onPressed: _check, child: const Text('再確認')),
          ]),
        );
      },
    );
  }
}

