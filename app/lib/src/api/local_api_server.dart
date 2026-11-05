// Local API Server: 外部プログラム向けの HTTP / WebSocket API（docs/api.md）
// 127.0.0.1 のみで待ち受け、トークン認証を必須にする。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/events.dart';
import '../protocol/akey_protocol.dart';

/// API から AppController の機能を使うためのインターフェース
abstract class ApiBackend {
  Map<String, dynamic> status();
  LedState get ledState;
  Future<bool> setLed(LedState state);
  DisplayContent get displayContent;
  Future<bool> setDisplay(DisplayContent content);
  Future<void> simulateButton(ButtonEventType type);

  /// ブロックの「メッセージを受け取ったとき」を動かす。受け取ったスクリプトの数を返す
  int sendMessage(String name, Object? value);

  /// 変数の値（名前 → 値）
  Map<String, Object?> get variables;
  void setVariable(String name, Object? value);

  Stream<AppEvent> get events;
}

class ApiConflict implements Exception {
  ApiConflict(this.message);
  final String message;
}

class LocalApiServer {
  LocalApiServer({required this.backend, required this.port, required String Function() token, this.onCaptureChanged})
      : _token = token;

  /// キーを専有しているクライアントが変わった
  final VoidCallback? onCaptureChanged;

  final ApiBackend backend;
  final int port;
  final String Function() _token;

  HttpServer? _server;
  StreamSubscription<AppEvent>? _eventSub;
  final Set<WebSocketChannel> _clients = {};

  /// キーを専有している WebSocket クライアント → 名前（ゲームなど）
  final Map<WebSocketChannel, String> _capturing = {};
  String? _error;

  bool get isRunning => _server != null;
  String? get error => _error;
  int get clientCount => _clients.length;

  /// 外部プログラムがキーを専有しているか（その間ブロックの「〜されたとき」は動かない）
  bool get captured => _capturing.isNotEmpty;

  /// 専有しているプログラムの名前
  List<String> get capturedBy => _capturing.values.toSet().toList();
  String get baseUrl => 'http://127.0.0.1:$port';

  Future<void> start() async {
    if (_server != null) return;
    try {
      _server = await shelf_io.serve(_handle, InternetAddress.loopbackIPv4, port, shared: false);
      _error = null;
    } on SocketException catch (e) {
      _error = 'ポート $port で待ち受けできません（他のアプリが使用中の可能性があります）: ${e.message}';
      return;
    }
    _eventSub = backend.events.listen(_broadcast);
  }

  Future<void> stop() async {
    await _eventSub?.cancel();
    _eventSub = null;
    for (final c in _clients.toList()) {
      unawaited(c.sink.close());
    }
    _clients.clear();
    await _server?.close(force: true);
    _server = null;
  }

  /// トークン再生成時などに、既存の WebSocket 接続を切る
  Future<void> dropClients() async {
    for (final c in _clients.toList()) {
      unawaited(c.sink.close(4001, 'token changed'));
    }
    _clients.clear();
  }

  // ---------------------------------------------------------------------------

  Future<Response> _handle(Request request) async {
    // DNS リバインディング・ブラウザからのアクセスを拒否
    final host = request.requestedUri.host;
    if (host != '127.0.0.1' && host != 'localhost') {
      return _json(403, {'error': 'forbidden host'});
    }
    if (request.headers.containsKey('origin')) {
      return _json(403, {'error': 'browser origins are not allowed'});
    }

    final path = request.url.path.replaceAll(RegExp(r'/+$'), '');

    if (path == 'v1/events') {
      final token = request.url.queryParameters['token'] ?? _bearer(request);
      if (!_tokenMatches(token)) return _json(401, {'error': 'invalid token'});
      return webSocketHandler(_onWebSocket)(request);
    }

    if (!_tokenMatches(_bearer(request))) {
      return _json(401, {'error': 'invalid token'});
    }

    try {
      if (path == 'v1/status' && request.method == 'GET') {
        return _json(200, backend.status());
      }
      if (path == 'v1/led') {
        switch (request.method) {
          case 'GET':
            return _json(200, backend.ledState.toJson());
          case 'PUT':
          case 'POST':
            final body = await _readJson(request);
            final state = LedState.fromJson(body);
            final delivered = await backend.setLed(state);
            return _json(200, {'led': state.toJson(), 'delivered': delivered});
          case 'DELETE':
            final delivered = await backend.setLed(LedState.off.copyWith(source: 'api'));
            return _json(200, {'led': backend.ledState.toJson(), 'delivered': delivered});
        }
        return _json(405, {'error': 'method not allowed'});
      }
      if (path == 'v1/display') {
        switch (request.method) {
          case 'GET':
            return _json(200, backend.displayContent.toJson());
          case 'PUT':
          case 'POST':
            final content = DisplayContent.fromJson(await _readJson(request));
            final delivered = await backend.setDisplay(content);
            return _json(200, {'display': content.toJson(), 'delivered': delivered});
          case 'DELETE':
            final delivered = await backend.setDisplay(DisplayContent.clear.copyWith(source: 'api'));
            return _json(200, {'display': backend.displayContent.toJson(), 'delivered': delivered});
        }
        return _json(405, {'error': 'method not allowed'});
      }
      if (path.startsWith('v1/messages/') && request.method == 'POST') {
        final name = _segment(path, 'v1/messages/');
        final text = await request.readAsString();
        Object? value;
        if (text.trim().isNotEmpty) {
          final json = jsonDecode(text);
          if (json is! Map<String, dynamic>) throw const FormatException('JSON オブジェクトを送ってください');
          value = json['value'];
        }
        final scripts = backend.sendMessage(name, value);
        return _json(200, {'name': name, 'value': value, 'scripts': scripts});
      }
      if (path == 'v1/variables' && request.method == 'GET') {
        return _json(200, {'variables': backend.variables});
      }
      if (path.startsWith('v1/variables/')) {
        final name = _segment(path, 'v1/variables/');
        switch (request.method) {
          case 'GET':
            final vars = backend.variables;
            if (!vars.containsKey(name)) return _json(404, {'error': 'unknown variable: $name'});
            return _json(200, {'name': name, 'value': vars[name]});
          case 'PUT':
          case 'POST':
            final body = await _readJson(request);
            if (!body.containsKey('value')) throw const FormatException('"value" が必要です');
            backend.setVariable(name, body['value']);
            return _json(200, {'name': name, 'value': backend.variables[name]});
        }
        return _json(405, {'error': 'method not allowed'});
      }
      if (path.startsWith('v1/virtual/') && request.method == 'POST') {
        final name = path.substring('v1/virtual/'.length);
        final type = ButtonEventType.fromWireName(name);
        if (type == null) return _json(404, {'error': 'unknown event: $name'});
        await backend.simulateButton(type);
        return _json(200, {'ok': true});
      }
      return _json(404, {'error': 'not found'});
    } on FormatException catch (e) {
      return _json(400, {'error': e.message});
    } on ApiConflict catch (e) {
      return _json(409, {'error': e.message});
    } catch (e) {
      return _json(500, {'error': e.toString()});
    }
  }

  void _onWebSocket(WebSocketChannel ws, String? protocol) {
    _clients.add(ws);
    ws.sink.add(jsonEncode({
      'type': 'hello',
      'status': backend.status(),
      'ts': DateTime.now().toIso8601String(),
    }));
    ws.stream.listen(
      (message) => _onClientMessage(ws, message),
      onDone: () => _removeClient(ws),
      onError: (_) => _removeClient(ws),
      cancelOnError: true,
    );
  }

  void _removeClient(WebSocketChannel ws) {
    _clients.remove(ws);
    if (_capturing.remove(ws) != null) onCaptureChanged?.call();
  }

  Future<void> _onClientMessage(WebSocketChannel ws, dynamic message) async {
    try {
      if (message is! String) throw const FormatException('テキストの JSON を送ってください');
      final json = jsonDecode(message);
      if (json is! Map<String, dynamic>) throw const FormatException('JSON オブジェクトを送ってください');
      switch (json['type']) {
        case 'ping':
          ws.sink.add(jsonEncode({'type': 'pong', 'ts': DateTime.now().toIso8601String()}));
        case 'led':
          final led = json['led'];
          if (led is! Map<String, dynamic>) throw const FormatException('"led" オブジェクトが必要です');
          await backend.setLed(LedState.fromJson(led));
        case 'display':
          final d = json['display'];
          if (d is! Map<String, dynamic>) throw const FormatException('"display" オブジェクトが必要です');
          await backend.setDisplay(DisplayContent.fromJson(d));
        case 'capture':
          // 接続している間だけキーを専有する（切断されたら自動で戻る）
          final on = json['on'] != false;
          final name = json['name'] is String && (json['name'] as String).trim().isNotEmpty
              ? (json['name'] as String).trim()
              : 'external';
          final changed = on ? _capturing[ws] != name : _capturing.containsKey(ws);
          if (on) {
            _capturing[ws] = name;
          } else {
            _capturing.remove(ws);
          }
          if (changed) onCaptureChanged?.call();
          ws.sink.add(jsonEncode({'type': 'capture', 'on': on, 'ts': DateTime.now().toIso8601String()}));
        case 'message':
          final name = json['name'];
          if (name is! String || name.trim().isEmpty) throw const FormatException('"name" が必要です');
          backend.sendMessage(name.trim(), json['value']);
        case 'variable':
          final name = json['name'];
          if (name is! String || name.trim().isEmpty) throw const FormatException('"name" が必要です');
          backend.setVariable(name.trim(), json['value']);
        default:
          throw FormatException('不明な type: ${json['type']}');
      }
    } on FormatException catch (e) {
      ws.sink.add(jsonEncode({'type': 'error', 'error': e.message}));
    } catch (e) {
      ws.sink.add(jsonEncode({'type': 'error', 'error': e.toString()}));
    }
  }

  void _broadcast(AppEvent event) {
    if (event is ActionAppEvent || event is ScriptAppEvent) return; // 実行結果は外部に出さない
    if (_clients.isEmpty) return;
    final text = jsonEncode(event.toJson());
    for (final c in _clients.toList()) {
      try {
        c.sink.add(text);
      } catch (_) {
        _clients.remove(c);
      }
    }
  }

  // ---------------------------------------------------------------------------

  /// パスの末尾（メッセージ名・変数名）。URL エンコードされた日本語も読む
  String _segment(String path, String prefix) {
    final raw = path.substring(prefix.length);
    if (raw.isEmpty || raw.contains('/')) throw const FormatException('名前が必要です');
    return Uri.decodeComponent(raw).trim();
  }

  String? _bearer(Request request) {
    final auth = request.headers['authorization'];
    if (auth == null) return null;
    const prefix = 'Bearer ';
    return auth.startsWith(prefix) ? auth.substring(prefix.length).trim() : null;
  }

  bool _tokenMatches(String? candidate) {
    final expected = _token();
    if (candidate == null || candidate.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ candidate.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<Map<String, dynamic>> _readJson(Request request) async {
    final text = await request.readAsString();
    if (text.length > 16 * 1024) throw const FormatException('リクエストが大きすぎます');
    if (text.trim().isEmpty) throw const FormatException('JSON の body が必要です');
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic>) throw const FormatException('JSON オブジェクトを送ってください');
    return json;
  }

  Response _json(int status, Object body) => Response(
        status,
        body: jsonEncode(body),
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
}
