import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../protocol/akey_protocol.dart';

/// LED の見た目をアニメーションで再現する（ファームウェアと同じ計算）。
class LedPreview extends StatefulWidget {
  const LedPreview({super.key, required this.state, required this.since, this.size = 56, this.mono = false});

  final LedState state;
  final DateTime since;
  final double size;

  /// 単色 LED として表示する（色は無視して明るさだけ反映する）
  final bool mono;

  @override
  State<LedPreview> createState() => _LedPreviewState();
}

class _LedPreviewState extends State<LedPreview> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      if (widget.state.mode == LedMode.blink || widget.state.mode == LedMode.breathe) {
        setState(() {});
      }
    })
      ..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final elapsed = DateTime.now().difference(widget.since).inMilliseconds;
    final level = s.levelAt(elapsed);
    final base = widget.mono
        ? Color.lerp(Colors.black, const Color(0xFFFFE9B0), s.brightness / 255)!
        : Color.fromARGB(255, s.r, s.g, s.b);
    final off = Theme.of(context).colorScheme.surfaceContainerHighest;
    final color = Color.lerp(off, base, level)!;
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        border: Border.all(color: Theme.of(context).dividerColor),
        boxShadow: level > 0.05
            ? [BoxShadow(color: base.withValues(alpha: 0.6 * level), blurRadius: 24, spreadRadius: 4)]
            : null,
      ),
    );
  }
}
