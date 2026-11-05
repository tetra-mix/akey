import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/events.dart';
import '../protocol/akey_protocol.dart';
import 'display_preview.dart';
import 'home_shell.dart';
import 'led_preview.dart';

class LedPage extends StatefulWidget {
  const LedPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<LedPage> createState() => _LedPageState();
}

class _LedPageState extends State<LedPage> {
  static const _presets = <(String, int, int, int)>[
    ('赤', 255, 0, 0),
    ('橙', 255, 120, 0),
    ('黄', 255, 220, 0),
    ('緑', 0, 255, 0),
    ('水', 0, 200, 255),
    ('青', 0, 0, 255),
    ('紫', 170, 0, 255),
    ('白', 255, 255, 255),
  ];

  LedState _draft = const LedState(mode: LedMode.solid, r: 0, g: 200, b: 255, source: 'app');
  DateTime _draftSince = DateTime.now();

  void _update(LedState s) => setState(() {
        _draft = s;
        _draftSince = DateTime.now();
      });

  Future<void> _apply() async {
    final delivered = await widget.controller.led.set(_draft.copyWith(source: 'app'));
    if (!mounted) return;
    showSnack(context, delivered ? 'LED を設定しました' : 'LED の状態を保存しました（デバイス接続時に反映されます）');
  }

  Future<void> _off() async {
    await widget.controller.led.turnOff();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    return PageScaffold(
      title: 'LED・画面',
      subtitle: 'デバイスの LED を手動で操作します。外部プログラムからは HTTP / WebSocket API で同じ操作ができます。',
      children: [
        SectionCard(
          title: '現在の状態',
          child: ListenableBuilder(
            listenable: Listenable.merge([c.led, c.devices]),
            builder: (context, _) {
              final s = c.led.state;
              final mono = c.devices.info?.isMono ?? false;
              return Row(
                children: [
                  LedPreview(state: s, since: c.led.since, mono: mono),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${s.mode.label}  ${s.isOff ? '' : mono ? '明るさ ${s.brightness}' : s.colorHex}', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          '設定元: ${s.source}${s.clearOnPress ? ' ・ 次の押下で消灯' : ''}'
                          '${c.devices.link == LinkState.connected ? '' : ' ・ デバイス未接続'}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: s.isOff ? null : _off,
                    icon: const Icon(Icons.lightbulb_outline),
                    label: const Text('消灯'),
                  ),
                ],
              );
            },
          ),
        ),
        SectionCard(
          title: '新しい設定',
          trailing: FilledButton.icon(
            onPressed: _apply,
            icon: const Icon(Icons.send),
            label: const Text('適用'),
          ),
          child: ListenableBuilder(
            listenable: c.devices,
            builder: (context, _) => _settings(theme, c.devices.info?.isMono ?? false),
          ),
        ),
        DisplayCard(controller: c),
      ],
    );
  }

  Widget _settings(ThemeData theme, bool mono) {
    return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  LedPreview(state: _draft, since: _draftSince, size: 44, mono: mono),
                  const SizedBox(width: 20),
                  Expanded(
                    child: SegmentedButton<LedMode>(
                      segments: [
                        for (final m in [LedMode.solid, LedMode.blink, LedMode.breathe])
                          ButtonSegment(value: m, label: Text(m.label)),
                      ],
                      selected: {_draft.mode == LedMode.off ? LedMode.solid : _draft.mode},
                      onSelectionChanged: (s) => _update(_draft.copyWith(mode: s.first)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (mono) ...[
                Text('このデバイスの LED は単色です。色は変えられないので明るさだけ設定します。',
                    style: theme.textTheme.bodySmall),
                _channel('明るさ', _draft.brightness, theme.colorScheme.primary,
                    (v) => _update(_draft.copyWith(r: v, g: v, b: v))),
              ] else ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (name, r, g, b) in _presets)
                    Tooltip(
                      message: name,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => _update(_draft.copyWith(r: r, g: g, b: b)),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: Color.fromARGB(255, r, g, b),
                            shape: BoxShape.circle,
                            border: Border.all(
                              width: _draft.r == r && _draft.g == g && _draft.b == b ? 3 : 1,
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              _channel('R', _draft.r, Colors.red, (v) => _update(_draft.copyWith(r: v))),
              _channel('G', _draft.g, Colors.green, (v) => _update(_draft.copyWith(g: v))),
              _channel('B', _draft.b, Colors.blue, (v) => _update(_draft.copyWith(b: v))),
              ],
              if (_draft.mode == LedMode.blink || _draft.mode == LedMode.breathe) ...[
                Row(children: [
                  const SizedBox(width: 80, child: Text('周期')),
                  Expanded(
                    child: Slider(
                      value: _draft.periodMs.toDouble(),
                      min: 200,
                      max: 4000,
                      divisions: 38,
                      onChanged: (v) => _update(_draft.copyWith(periodMs: v.round())),
                    ),
                  ),
                  SizedBox(width: 80, child: Text('${_draft.periodMs} ms', textAlign: TextAlign.end)),
                ]),
                Row(children: [
                  const SizedBox(width: 80, child: Text('回数')),
                  Expanded(
                    child: Slider(
                      value: _draft.repeat.toDouble(),
                      min: 0,
                      max: 20,
                      divisions: 20,
                      onChanged: (v) => _update(_draft.copyWith(repeat: v.round())),
                    ),
                  ),
                  SizedBox(
                    width: 80,
                    child: Text(_draft.repeat == 0 ? '無限' : '${_draft.repeat} 回', textAlign: TextAlign.end),
                  ),
                ]),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('次にキーを押したら消灯する（通知の確認）'),
                value: _draft.clearOnPress,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(clearOnPress: v)),
              ),
            ],
          );
  }

  Widget _channel(String label, int value, Color color, ValueChanged<int> onChanged) {
    return Row(
      children: [
        SizedBox(width: 80, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.toDouble(),
            min: 0,
            max: 255,
            activeColor: color,
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
        SizedBox(width: 80, child: Text('$value', textAlign: TextAlign.end)),
      ],
    );
  }
}

/// 画面付きデバイス（AtomS3 など）の表示を設定する
class DisplayCard extends StatefulWidget {
  const DisplayCard({super.key, required this.controller});

  final AppController controller;

  @override
  State<DisplayCard> createState() => _DisplayCardState();
}

class _DisplayCardState extends State<DisplayCard> {
  static const _colors = ['#ffffff', '#000000', '#ff3b30', '#ff9500', '#ffcc00', '#34c759', '#00c8ff', '#007aff', '#af52de'];

  late final TextEditingController _text = TextEditingController(text: widget.controller.display.content.text);
  late DisplayContent _draft = widget.controller.display.content.isClear
      ? const DisplayContent(text: 'Hello')
      : widget.controller.display.content;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _update({String? text, String? fg, String? bg, int? size}) => setState(() {
        _draft = DisplayContent(
          text: text ?? _draft.text,
          fg: fg ?? _draft.fg,
          bg: bg ?? _draft.bg,
          size: size ?? _draft.size,
        );
      });

  Future<void> _apply() async {
    final delivered = await widget.controller.display.set(_draft.copyWith(source: 'app'));
    if (!mounted) return;
    showSnack(context, delivered ? '画面に表示しました' : '保存しました（画面付きデバイスの接続時に反映されます）');
  }

  Widget _swatches(String selected, ValueChanged<String> onTap) => Wrap(spacing: 6, runSpacing: 6, children: [
        for (final hex in _colors)
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => onTap(hex),
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: DisplayPreview.colorOf(hex),
                border: Border.all(color: Theme.of(context).colorScheme.outline, width: selected == hex ? 3 : 1),
              ),
            ),
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([c.display, c.devices]),
      builder: (context, _) {
        final connected = c.devices.link == LinkState.connected;
        final editor = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _text,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(labelText: '表示する文字', isDense: true),
              onChanged: (t) => _update(text: t),
            ),
            const SizedBox(height: 12),
            Text('文字の色', style: theme.textTheme.labelMedium),
            const SizedBox(height: 6),
            _swatches(_draft.fg, (h) => _update(fg: h)),
            const SizedBox(height: 10),
            Text('背景の色', style: theme.textTheme.labelMedium),
            const SizedBox(height: 6),
            _swatches(_draft.bg, (h) => _update(bg: h)),
            const SizedBox(height: 12),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 0, label: Text('自動')),
                ButtonSegment(value: 1, label: Text('小')),
                ButtonSegment(value: 2, label: Text('中')),
                ButtonSegment(value: 3, label: Text('大')),
              ],
              selected: {_draft.size},
              onSelectionChanged: (s) => _update(size: s.first),
            ),
          ],
        );
        final previews = Column(children: [
          DisplayPreview(content: _draft, connected: connected, size: 120),
          const SizedBox(height: 4),
          Text('プレビュー', style: theme.textTheme.bodySmall),
          const SizedBox(height: 10),
          DisplayPreview(content: c.display.content, connected: connected, size: 72),
          const SizedBox(height: 4),
          Text('今の表示', style: theme.textTheme.bodySmall),
        ]);
        final narrow = MediaQuery.sizeOf(context).width < 640;
        return SectionCard(
          title: '画面',
          trailing: Wrap(spacing: 8, children: [
            TextButton(
              onPressed: c.display.content.isClear ? null : () => c.display.clear(),
              child: const Text('ステータス表示に戻す'),
            ),
            FilledButton.icon(
              onPressed: _draft.text.isEmpty ? null : _apply,
              icon: const Icon(Icons.send),
              label: const Text('表示'),
            ),
          ]),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (connected && !c.display.available)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('接続中のデバイスには画面がありません（AtomS3 など画面付きのボードで使えます）。',
                      style: theme.textTheme.bodySmall),
                ),
              if (narrow) ...[
                Center(child: previews),
                const SizedBox(height: 16),
                editor,
              ] else
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  previews,
                  const SizedBox(width: 24),
                  Expanded(child: editor),
                ]),
            ],
          ),
        );
      },
    );
  }
}
