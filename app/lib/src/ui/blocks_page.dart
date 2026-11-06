// ブロック画面: Scratch のようにブロックを組み合わせて、AKey の動きを作る。
// 左〜中央がブロックエディタ（Blockly）、右が「ステージ」（LED・画面のプレビュー、仮想キー、変数、ログ）。

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/events.dart';
import '../program/program.dart';
import '../program/runner.dart';
import '../program/templates.dart';
import '../protocol/akey_protocol.dart';
import 'blockly_editor.dart';
import 'display_preview.dart';
import 'led_preview.dart';

class BlocksPage extends StatefulWidget {
  const BlocksPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<BlocksPage> createState() => _BlocksPageState();
}

class _BlocksPageState extends State<BlocksPage> {
  final _editor = BlocklyEditorController();
  late final Map<String, dynamic> _initial = cloneJson(widget.controller.settings.program);
  Set<String> _shownErrors = {};

  ProgramRunner get _runner => widget.controller.runner;

  @override
  void initState() {
    super.initState();
    _runner.addListener(_syncRunState);
  }

  @override
  void dispose() {
    _runner.removeListener(_syncRunState);
    super.dispose();
  }

  /// 実行中のブロックを光らせ、失敗したブロックに警告を付ける
  void _syncRunState() {
    unawaited(_editor.setRunning(_runner.activeBlockIds));
    final errors = _runner.errors;
    for (final id in _shownErrors.difference(errors.keys.toSet())) {
      unawaited(_editor.setWarning(id, null));
    }
    for (final e in errors.values) {
      if (!_shownErrors.contains(e.blockId)) unawaited(_editor.setWarning(e.blockId, e.message));
    }
    _shownErrors = errors.keys.toSet();
  }

  Future<void> _onEditorReady() async {
    _syncRunState();
    final platform = widget.controller.platform;
    final (apps, shortcuts) = await (platform.listApplications(), platform.listShortcuts()).wait;
    await _editor.setApps(apps);
    await _editor.setShortcuts(shortcuts);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final editor = Column(
      children: [
        _Toolbar(onTemplate: (t) => _editor.append(t.toJson())),
        const Divider(height: 1),
        _InputPermissionBanner(controller: c),
        _CaptureBanner(controller: c),
        Expanded(
          child: BlocklyEditor(
            controller: _editor,
            initialState: _initial,
            onChanged: c.setProgram,
            onRunScript: (id) => _runner.runScript(id),
            onReady: _onEditorReady,
          ),
        ),
      ],
    );
    final wide = MediaQuery.sizeOf(context).width >= 980;
    if (wide) {
      return Row(
        children: [
          Expanded(child: editor),
          const VerticalDivider(width: 1),
          SizedBox(width: 272, child: _Stage(controller: c)),
        ],
      );
    }
    return Scaffold(
      body: editor,
      floatingActionButton: FloatingActionButton.small(
        tooltip: 'ステージ',
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => SizedBox(height: 520, child: _Stage(controller: c)),
        ),
        child: const Icon(Icons.smart_display_outlined),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
    );
  }
}

// -----------------------------------------------------------------------------
// エディタの上の帯（使い方のヒントと「例を追加」）
// -----------------------------------------------------------------------------

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.onTemplate});

  final ValueChanged<BlockTemplate> onTemplate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.bodySmall?.copyWith(color: theme.hintColor);
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const SizedBox(width: 16),
          Icon(Icons.touch_app_outlined, size: 16, color: theme.hintColor),
          const SizedBox(width: 6),
          Expanded(
            child: Text('「〜したとき」の下にブロックをつなぐ。きっかけをクリックで実行、もう一度で停止。', style: hint, overflow: TextOverflow.ellipsis),
          ),
          PopupMenuButton<BlockTemplate>(
            tooltip: 'よく使う組み合わせを追加',
            onSelected: onTemplate,
            position: PopupMenuPosition.under,
            itemBuilder: (context) => [
              for (final t in blockTemplates)
                PopupMenuItem(
                  value: t,
                  child: SizedBox(
                    width: 300,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(t.title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(t.description, style: hint),
                      ],
                    ),
                  ),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.auto_awesome_outlined, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  Text('例を追加', style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary)),
                  Icon(Icons.arrow_drop_down, color: theme.colorScheme.primary),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// ステージ
// -----------------------------------------------------------------------------

class _Stage extends StatelessWidget {
  const _Stage({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);
    final label = theme.textTheme.labelMedium?.copyWith(color: theme.hintColor);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Row(
          children: [
            Text('ステージ', style: theme.textTheme.titleMedium),
            const Spacer(),
            ListenableBuilder(
              listenable: c.runner,
              builder: (context, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton.filledTonal(
                    tooltip: '▶ 開始したとき を実行',
                    icon: const Icon(Icons.play_arrow),
                    onPressed: () {
                      if (c.runner.runStart() == 0) {
                        _snack(context, '「▶ 開始したとき」のブロックがありません');
                      }
                    },
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'すべて止める',
                    icon: const Icon(Icons.stop),
                    onPressed: c.runner.runningScripts.isEmpty ? null : c.runner.stopAll,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _DevicePreview(controller: c),
        const SizedBox(height: 12),
        _KeyButtons(controller: c),
        const SizedBox(height: 20),
        Text('変数', style: label),
        const SizedBox(height: 6),
        _Variables(controller: c),
        const SizedBox(height: 20),
        Text('ログ', style: label),
        const SizedBox(height: 6),
        _RecentLog(controller: c),
      ],
    );
  }
}

class _DevicePreview extends StatelessWidget {
  const _DevicePreview({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return ListenableBuilder(
      listenable: Listenable.merge([c.devices, c.led, c.display]),
      builder: (context, _) {
        final info = c.devices.info;
        final connected = c.devices.link == LinkState.connected;
        final mono = info?.isMono ?? false;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: const Color(0xFF2A2D33), borderRadius: BorderRadius.circular(20)),
          child: Column(
            children: [
              if (info == null || info.hasDisplay)
                DisplayPreview(content: c.display.content, connected: connected, size: 136)
              else
                const SizedBox(height: 8),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  LedPreview(state: c.led.state, since: c.led.since, size: 22, mono: mono),
                  const SizedBox(width: 10),
                  Text(
                    connected ? (info?.name ?? 'AKey') : '未接続',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// ボタン操作を試す。仮想デバイスのときは実機と同じ判定に、実機のときはきっかけだけを直接起こす
class _KeyButtons extends StatelessWidget {
  const _KeyButtons({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    Future<void> fire(ButtonEventType type) async {
      final v = c.devices.virtualDevice;
      if (v != null) {
        await v.simulate(type);
      } else {
        c.bus.publish(ButtonAppEvent(ButtonEvent(type: type, seq: 0, durationMs: 0)));
      }
    }

    return Row(
      children: [
        for (final (type, label) in const [
          (ButtonEventType.click, 'クリック'),
          (ButtonEventType.doubleClick, 'ダブル'),
          (ButtonEventType.longPress, '長押し'),
        ]) ...[
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
              onPressed: () => fire(type),
              child: Text(label, style: const TextStyle(fontSize: 12)),
            ),
          ),
          if (type != ButtonEventType.longPress) const SizedBox(width: 6),
        ],
      ],
    );
  }
}

class _Variables extends StatelessWidget {
  const _Variables({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final r = controller.runner;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([r, controller]),
      builder: (context, _) {
        final names = r.variableNames;
        if (names.isEmpty) {
          return Text(
            '「変数」のカテゴリで作れます。API から読み書きもできます。',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
          );
        }
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final n in names)
              Tooltip(
                message: 'クリックで値を変える',
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _edit(context, n),
                  child: _chip(theme, n, r.variables[n]),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _chip(ThemeData theme, String n, Object? value) => Container(
    padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
    decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(6)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(n, style: theme.textTheme.bodySmall),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: const Color(0xFFFF8C1A), borderRadius: BorderRadius.circular(10)),
          child: Text(
            toText(value ?? 0),
            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );

  Future<void> _edit(BuildContext context, String name) async {
    final r = controller.runner;
    final field = TextEditingController(text: toText(r.variables[name] ?? 0));
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('変数「$name」'),
        content: TextField(
          controller: field,
          autofocus: true,
          decoration: const InputDecoration(helperText: '数として読めるものは数になります'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
          FilledButton(onPressed: () => Navigator.pop(context, field.text), child: const Text('変更')),
        ],
      ),
    );
    field.dispose();
    if (value == null) return;
    final v = value.trim();
    r.setVariable(name, num.tryParse(v) ?? (v == 'true' || v == 'false' ? v == 'true' : value), source: 'app');
  }
}

class _RecentLog extends StatelessWidget {
  const _RecentLog({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(fontFamily: 'Menlo', fontSize: 11);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final items = controller.log
            .where((e) => e is ActionAppEvent || e is ScriptAppEvent || e is MessageAppEvent || e is ButtonAppEvent)
            .take(12)
            .toList();
        if (items.isEmpty) return Text('まだありません', style: style?.copyWith(color: theme.hintColor));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final e in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '${_time(e.timestamp)} ${e.describe()}',
                  style: style?.copyWith(
                    color: switch (e) {
                      ActionAppEvent(error: final err) when err != null => theme.colorScheme.error,
                      ScriptAppEvent(error: final err) when err != null => theme.colorScheme.error,
                      _ => null,
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  static String _time(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }
}

void _snack(BuildContext context, String message) {
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating, width: 420));
}

// -----------------------------------------------------------------------------
// 外部プログラム（ゲームなど）がキーを専有しているとき
// -----------------------------------------------------------------------------

class _CaptureBanner extends StatelessWidget {
  const _CaptureBanner({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.api.captured) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: scheme.tertiaryContainer, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(Icons.sports_esports_outlined, color: scheme.onTertiaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '「${controller.api.capturedBy.join('・')}」がキーを使っています。'
                'その間、キーで動くスクリプト（クリックされたとき など）は止めています。',
                style: TextStyle(color: scheme.onTertiaryContainer),
              ),
            ),
          ]),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// キー入力・クリックのブロックを使っているのに許可が無いとき、許可の手順を出す
// -----------------------------------------------------------------------------

class _InputPermissionBanner extends StatefulWidget {
  const _InputPermissionBanner({required this.controller});

  final AppController controller;

  @override
  State<_InputPermissionBanner> createState() => _InputPermissionBannerState();
}

class _InputPermissionBannerState extends State<_InputPermissionBanner> with WidgetsBindingObserver {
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
        final used = Program(c.settings.program).uses(inputBlockTypes);
        if (_allowed != false || !used) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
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
            ],
          ),
        );
      },
    );
  }
}
