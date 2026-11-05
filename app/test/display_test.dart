import 'dart:convert';

import 'package:akey_companion/src/protocol/akey_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('encode text with colors and size', () {
    final d = DisplayContent.fromJson({'text': 'ビルド OK', 'fg': '#0f0', 'bg': '#102030', 'size': 2});
    final b = d.encode();
    expect(b.sublist(0, 8), [1, 0, 255, 0, 0x10, 0x20, 0x30, 2]);
    expect(utf8.decode(b.sublist(8)), 'ビルド OK');
  });

  test('clear encodes to empty', () {
    expect(DisplayContent.clear.encode(), isEmpty);
    expect(DisplayContent.fromJson({}).isClear, isTrue);
  });

  test('validation', () {
    expect(() => DisplayContent.fromJson({'text': 'あ' * 70}), throwsFormatException);
    expect(() => DisplayContent.fromJson({'text': 'x', 'size': 9}), throwsFormatException);
    expect(() => DisplayContent.fromJson({'text': 3}), throwsFormatException);
  });

  test('device info display field', () {
    final info = DeviceInfo.parse(utf8.encode('{"proto":1,"led":"mono","display":"128x128"}'),
        name: 'AKey-0001', fallbackId: 'x');
    expect(info.hasDisplay, isTrue);
    expect(DeviceInfo.parse(utf8.encode('{"proto":1}'), name: 'n', fallbackId: 'x').hasDisplay, isFalse);
  });
}
