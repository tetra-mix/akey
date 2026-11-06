import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../core/events.dart';
import '../platform/system_integration.dart';
import 'home_shell.dart';

class DeveloperPage extends StatefulWidget {
  const DeveloperPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<DeveloperPage> createState() => _DeveloperPageState();
}

class _DeveloperPageState extends State<DeveloperPage> {
  bool _showToken = false;

  Future<void> _openGame() async {
    if (await SystemIntegration.openApp('dev.akey.blaster')) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('AKEY BLASTER が見つかりません。examples/blaster/macos/build.sh --install でインストールできます'),
    ));
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    showSnack(context, '$what をコピーしました');
  }

  Future<void> _confirmRegenerate() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('トークンを再生成しますか？'),
        content: const Text('現在のトークンを使っているプログラムは接続できなくなります。'
            '~/.akey/api.json は新しいトークンで更新されます。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('再生成')),
        ],
      ),
    );
    if (ok == true) {
      await widget.controller.regenerateToken();
      if (mounted) showSnack(context, 'トークンを再生成しました');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    final mono = theme.textTheme.bodyMedium?.copyWith(fontFamily: 'Menlo');
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final token = c.settings.apiToken;
        final curl = "curl -s -X PUT ${c.api.baseUrl}/v1/led \\\n"
            "  -H 'Authorization: Bearer $token' \\\n"
            "  -H 'Content-Type: application/json' \\\n"
            "  -d '{\"mode\":\"blink\",\"color\":\"#00ff00\",\"clearOnPress\":true,\"source\":\"curl\"}'"
            "\n\n# ブロックの「メッセージ build_done を受け取ったとき」を動かす\n"
            "curl -s -X POST ${c.api.baseUrl}/v1/messages/build_done \\\n"
            "  -H 'Authorization: Bearer $token' \\\n"
            "  -H 'Content-Type: application/json' -d '{\"value\":\"OK\"}'\n\n"
            "# ブロックの変数を見る\n"
            "curl -s ${c.api.baseUrl}/v1/variables -H 'Authorization: Bearer $token'";
        return PageScaffold(
          title: '開発者',
          subtitle: '外部プログラムから、ボタンイベントの購読、LED・画面の操作、ブロックへのメッセージ送信と変数の読み書きができます。詳細は docs/api.md を参照してください。',
          children: [
            SectionCard(
              title: 'ローカル API',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (c.api.isRunning) ...[
                    _kv('HTTP', c.api.baseUrl, mono),
                    _kv('WebSocket', '${c.api.baseUrl.replaceFirst('http', 'ws')}/v1/events?token=…', mono),
                    _kv('接続情報', '~/.akey/api.json', mono),
                  ] else
                    Text(c.api.error ?? 'API サーバーは停止しています',
                        style: TextStyle(color: theme.colorScheme.error)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const SizedBox(width: 100, child: Text('トークン')),
                      Expanded(
                        child: SelectableText(
                          _showToken ? token : '•' * 24,
                          style: mono,
                        ),
                      ),
                      IconButton(
                        tooltip: _showToken ? '隠す' : '表示',
                        onPressed: () => setState(() => _showToken = !_showToken),
                        icon: Icon(_showToken ? Icons.visibility_off : Icons.visibility),
                      ),
                      IconButton(
                        tooltip: 'コピー',
                        onPressed: () => _copy(token, 'トークン'),
                        icon: const Icon(Icons.copy),
                      ),
                      TextButton(onPressed: _confirmRegenerate, child: const Text('再生成')),
                    ],
                  ),
                ],
              ),
            ),
            SectionCard(
              title: 'API で遊ぶ',
              child: Row(
                children: [
                  const Expanded(
                    child: Text('AKEY BLASTER は、この API で AKey とつながる連打シューティングです。'
                        'ゲームの画面が見えている間はキーがゲーム専用になり、ブロックは動きません。'),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(
                    onPressed: _openGame,
                    icon: const Icon(Icons.sports_esports_outlined),
                    label: const Text('AKEY BLASTER で遊ぶ'),
                  ),
                ],
              ),
            ),
            SectionCard(
              title: '試してみる',
              trailing: IconButton(
                tooltip: 'コピー',
                onPressed: () => _copy(curl, 'コマンド'),
                icon: const Icon(Icons.copy),
              ),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  _showToken ? curl : curl.replaceAll(token, '<token>'),
                  style: mono?.copyWith(fontSize: 12),
                ),
              ),
            ),
            SectionCard(
              title: 'イベントログ',
              trailing: Text('WebSocket 接続 ${c.api.clientCount} 件', style: theme.textTheme.bodySmall),
              child: c.log.isEmpty
                  ? const Text('まだイベントはありません')
                  : Column(
                      children: [
                        for (final e in c.log.take(80)) _logRow(e, theme),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _kv(String k, String v, TextStyle? mono) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          SizedBox(width: 100, child: Text(k)),
          Expanded(child: SelectableText(v, style: mono)),
        ]),
      );

  Widget _logRow(AppEvent e, ThemeData theme) {
    final t = e.timestamp;
    String two(int n) => n.toString().padLeft(2, '0');
    final time = '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
    final (icon, color) = switch (e) {
      ButtonAppEvent() => (Icons.keyboard_alt_outlined, theme.colorScheme.primary),
      ConnectionAppEvent() => (Icons.bluetooth, theme.colorScheme.tertiary),
      LedAppEvent() => (Icons.lightbulb_outline, theme.colorScheme.secondary),
      DisplayAppEvent() => (Icons.crop_square, theme.colorScheme.secondary),
      ActionAppEvent(error: final err) =>
        (err == null ? Icons.check : Icons.error_outline, err == null ? Colors.green : theme.colorScheme.error),
      ScriptAppEvent(error: final err) =>
        (err == null ? Icons.play_arrow : Icons.error_outline, err == null ? Colors.orange : theme.colorScheme.error),
      MessageAppEvent() => (Icons.mail_outline, theme.colorScheme.primary),
      VariableAppEvent() => (Icons.data_object, Colors.deepOrange),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(width: 70, child: Text(time, style: theme.textTheme.bodySmall)),
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(e.describe())),
        ],
      ),
    );
  }
}
