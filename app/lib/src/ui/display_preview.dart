import 'package:flutter/material.dart';

import '../protocol/akey_protocol.dart';

IconData displayIconData(DisplayIcon i) => _iconData(i);

/// デバイスの画面（128x128）の見た目を再現する。text が空ならステータス画面。
class DisplayPreview extends StatelessWidget {
  const DisplayPreview({super.key, required this.content, this.connected = false, this.size = 128});

  final DisplayContent content;
  final bool connected;
  final double size;

  static Color colorOf(String hex) {
    final rgb = parseHexColor(hex);
    return Color.fromARGB(255, rgb[0], rgb[1], rgb[2]);
  }

  @override
  Widget build(BuildContext context) {
    final scale = size / 128;
    final Widget body;
    if (content.isClear) {
      body = Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text('AKey', style: TextStyle(color: Colors.white, fontSize: 20 * scale)),
        SizedBox(height: 6 * scale),
        Text(
          connected ? '接続中' : '接続待ち',
          style: TextStyle(color: connected ? Colors.greenAccent : Colors.orangeAccent, fontSize: 16 * scale),
        ),
      ]);
    } else if (content.isTimer) {
      final r = content.remainingSeconds();
      final fg = colorOf(content.fg);
      body = Stack(alignment: Alignment.center, children: [
        SizedBox(
          width: 100 * scale,
          height: 100 * scale,
          child: CircularProgressIndicator(
            value: r / content.timerSeconds,
            strokeWidth: 8 * scale,
            color: fg,
            backgroundColor: fg.withValues(alpha: 0.2),
          ),
        ),
        Column(mainAxisSize: MainAxisSize.min, children: [
          Text(r == 0 ? 'おわり' : '${r ~/ 60}:${(r % 60).toString().padLeft(2, '0')}',
              style: TextStyle(color: Colors.white, fontSize: 24 * scale, fontWeight: FontWeight.bold)),
          if (content.text.isNotEmpty)
            Text(content.text, style: TextStyle(color: fg, fontSize: 12 * scale), overflow: TextOverflow.ellipsis),
        ]),
      ]);
    } else if (content.isIcon) {
      body = Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(_iconData(content.icon!), color: colorOf(content.fg), size: (content.text.isEmpty ? 80 : 64) * scale),
        if (content.text.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 8 * scale),
            child: Text(content.text,
                style: TextStyle(color: Colors.white, fontSize: 16 * scale), overflow: TextOverflow.ellipsis),
          ),
      ]);
    } else {
      // 実機と同じく、収まる範囲で大きく表示する
      body = Padding(
        padding: EdgeInsets.all(10 * scale),
        child: Center(
          child: FittedBox(
            fit: content.size == 0 ? BoxFit.scaleDown : BoxFit.none,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 108 * scale),
              child: Text(
                content.text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colorOf(content.fg),
                  fontSize: 20 * scale * (content.size == 0 ? 3 : content.size),
                  height: 1.1,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: content.isClear ? Colors.black : colorOf(content.bg),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF2A2A2A), width: 6),
      ),
      child: body,
    );
  }
}

IconData _iconData(DisplayIcon i) => switch (i) {
      DisplayIcon.check => Icons.check_circle,
      DisplayIcon.cross => Icons.cancel,
      DisplayIcon.alert => Icons.warning_rounded,
      DisplayIcon.play => Icons.play_arrow_rounded,
      DisplayIcon.pause => Icons.pause_rounded,
      DisplayIcon.stop => Icons.stop_rounded,
      DisplayIcon.mic => Icons.mic,
      DisplayIcon.micOff => Icons.mic_off,
      DisplayIcon.bell => Icons.notifications,
      DisplayIcon.heart => Icons.favorite,
      DisplayIcon.star => Icons.star,
    };
