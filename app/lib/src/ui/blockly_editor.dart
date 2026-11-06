// Blockly のブロックエディタ（WebView の中で動く。assets/blockly/）。
// 編集だけを担当し、組んだプログラムは JSON で受け取る。実行は ProgramRunner（Dart）が行う。

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

class BlocklyEditorController {
  WebViewController? _web;
  bool _ready = false;

  bool get isReady => _ready;

  Future<void> _call(String js) async {
    if (!_ready || _web == null) return;
    try {
      await _web!.runJavaScript(js);
    } catch (e) {
      debugPrint('[blockly] $e');
    }
  }

  Future<void> load(Map<String, dynamic> state) => _call('akey.load(${jsonEncode(state)})');

  Future<void> setRunning(Iterable<String> blockIds) => _call('akey.setRunning(${jsonEncode(blockIds.toList())})');

  Future<void> setWarning(String blockId, String? text) => _call('akey.setWarning(${jsonEncode(blockId)}, ${jsonEncode(text)})');

  Future<void> clearWarnings() => _call('akey.clearWarnings()');

  Future<void> setDark(bool dark) => _call('akey.setDark($dark)');

  /// 例（テンプレート）を足す（形は lib/src/program/templates.dart）
  Future<void> append(Map<String, dynamic> template) => _call('akey.append(${jsonEncode(template)})');

  /// 「開く」ブロックのアプリ名の候補
  Future<void> setApps(List<String> names) => _call('akey.setApps(${jsonEncode(names)})');

  Future<void> setShortcuts(List<String> names) => _call('akey.setShortcuts(${jsonEncode(names)})');
}

class BlocklyEditor extends StatefulWidget {
  const BlocklyEditor({
    super.key,
    required this.controller,
    required this.initialState,
    required this.onChanged,
    required this.onRunScript,
    this.onReady,
  });

  final BlocklyEditorController controller;

  /// 最初に読み込むプログラム（Blockly の JSON）
  final Map<String, dynamic> initialState;
  final ValueChanged<Map<String, dynamic>> onChanged;

  /// きっかけブロックがクリックされた（そのスクリプトを実行する）
  final ValueChanged<String> onRunScript;

  /// エディタが使えるようになった
  final VoidCallback? onReady;

  @override
  State<BlocklyEditor> createState() => _BlocklyEditorState();
}

class _BlocklyEditorState extends State<BlocklyEditor> {
  late final WebViewController _web;
  String? _error;
  bool? _dark;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('AKeyBridge', onMessageReceived: (m) => _onMessage(m.message))
      ..setNavigationDelegate(NavigationDelegate(
        // エディタの外へは移動させない
        onNavigationRequest: (r) =>
            r.url.startsWith('file:') || r.url == 'about:blank' ? NavigationDecision.navigate : NavigationDecision.prevent,
      ));
    widget.controller._web = _web;
    _web.loadFlutterAsset('assets/blockly/index.html');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (_dark != dark) {
      _dark = dark;
      widget.controller.setDark(dark);
    }
  }

  @override
  void dispose() {
    widget.controller
      .._ready = false
      .._web = null;
    super.dispose();
  }

  void _onMessage(String raw) {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'ready':
        widget.controller._ready = true;
        debugPrint('[blockly] ready (Blockly ${msg['version']})');
        widget.controller.load(widget.initialState);
        if (_dark != null) widget.controller.setDark(_dark!);
        widget.onReady?.call();
      case 'change':
        final state = msg['state'];
        if (state is Map<String, dynamic>) widget.onChanged(state);
      case 'run':
        final id = msg['id'];
        if (id is String) widget.onRunScript(id);
      case 'error':
        debugPrint('[blockly] error: ${msg['message']}');
        if (mounted) setState(() => _error = '${msg['message']}');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      Positioned.fill(child: WebViewWidget(controller: _web)),
      if (_error != null)
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Material(
            color: Theme.of(context).colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
            child: ListTile(
              dense: true,
              title: Text('ブロックエディタのエラー: $_error'),
              trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _error = null)),
            ),
          ),
        ),
    ]);
  }
}
