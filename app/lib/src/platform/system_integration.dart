import 'dart:io';

import 'package:flutter/services.dart';

/// Mac のシステムとの連携（ログイン時の起動、ほかのアプリを開く）
class SystemIntegration {
  static const _channel = MethodChannel('akey/system');

  /// ログイン時に起動するか。この Mac では設定できないときは null
  static Future<bool?> loginItem() async {
    if (!Platform.isMacOS) return null;
    try {
      return await _channel.invokeMethod<bool>('loginItem');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<bool?> setLoginItem(bool on) => _channel.invokeMethod<bool>('setLoginItem', {'on': on});

  /// インストールされているアプリを開く。見つからなければ false
  static Future<bool> openApp(String bundleId) async {
    if (!Platform.isMacOS) return false;
    try {
      return await _channel.invokeMethod<bool>('openApp', {'bundleId': bundleId}) ?? false;
    } on MissingPluginException {
      return false;
    }
  }
}
