import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/events.dart';
import 'blocks_page.dart';
import 'developer_page.dart';
import 'device_page.dart';
import 'led_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final pages = [
      DevicePage(controller: c),
      BlocksPage(controller: c),
      LedPage(controller: c),
      DeveloperPage(controller: c),
    ];
    const destinations = [
      (Icons.bluetooth, 'デバイス'),
      (Icons.extension_outlined, 'ブロック'),
      (Icons.lightbulb_outline, 'LED'),
      (Icons.code, '開発者'),
    ];
    // 狭い画面（スマホ）は下のタブ、広い画面（Mac・タブレット）は左のレール
    final narrow = MediaQuery.sizeOf(context).width < 640;
    if (narrow) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('AKey'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ListenableBuilder(
                listenable: c.devices,
                builder: (context, _) => _ConnectionDot(link: c.devices.link, compact: true),
              ),
            ),
          ],
        ),
        body: SafeArea(child: IndexedStack(index: _index, children: pages)),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          destinations: [for (final (icon, label) in destinations) NavigationDestination(icon: Icon(icon), label: label)],
        ),
      );
    }
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            labelType: NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: ListenableBuilder(
                listenable: c.devices,
                builder: (context, _) => _ConnectionDot(link: c.devices.link),
              ),
            ),
            destinations: [
              for (final (icon, label) in destinations)
                NavigationRailDestination(icon: Icon(icon), label: Text(label)),
            ],
          ),
          const VerticalDivider(width: 1),
          // ページを作り直さない（ブロックエディタの WebView を読み込み直さず、編集中の内容も失わない）
          Expanded(child: IndexedStack(index: _index, children: pages)),
        ],
      ),
    );
  }
}

class _ConnectionDot extends StatelessWidget {
  const _ConnectionDot({required this.link, this.compact = false});

  final LinkState link;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final (color, label) = switch (link) {
      LinkState.connected => (Colors.green, '接続中'),
      LinkState.connecting => (Colors.orange, '接続処理中'),
      LinkState.scanning => (Colors.orange, '検索中'),
      LinkState.disconnected => (Colors.grey, '未接続'),
    };
    if (compact) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: 10, color: color),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color)),
      ]);
    }
    return Tooltip(
      message: label,
      child: Column(
        children: [
          Icon(Icons.keyboard_alt_outlined, color: color, size: 28),
          const SizedBox(height: 4),
          Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color)),
        ],
      ),
    );
  }
}

/// 各ページ共通のレイアウト
class PageScaffold extends StatelessWidget {
  const PageScaffold({super.key, required this.title, required this.children, this.subtitle});

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // スマホは余白を詰め、広い画面では読みやすい幅に収める
    final width = MediaQuery.sizeOf(context).width;
    final side = width < 640 ? 16.0 : 28.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(side, 24, side, 32),
      children: [
        Text(title, style: theme.textTheme.headlineSmall),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(subtitle!, style: theme.textTheme.bodyMedium?.copyWith(color: theme.hintColor)),
        ],
        const SizedBox(height: 20),
        ...children,
      ],
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                if (trailing != null) trailing!,
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

void showSnack(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(message),
    backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    behavior: SnackBarBehavior.floating,
    width: 420,
  ));
}
