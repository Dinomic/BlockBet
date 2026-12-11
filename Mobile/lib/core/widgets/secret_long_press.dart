import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Calls [onTriggered] when the child is pressed and held for [duration] (3 s by default) without the finger
/// moving away. Nothing shows while holding, on purpose: it opens a hidden screen.
class SecretLongPress extends StatefulWidget {
  const SecretLongPress({
    super.key,
    required this.child,
    required this.onTriggered,
    this.duration = const Duration(seconds: 3),
  });

  final Widget child;
  final VoidCallback onTriggered;
  final Duration duration;

  @override
  State<SecretLongPress> createState() => _SecretLongPressState();
}

class _SecretLongPressState extends State<SecretLongPress> {
  Timer? _timer;
  Offset? _start;

  void _begin(PointerDownEvent event) {
    _cancel();
    _start = event.position;
    _timer = Timer(widget.duration, () {
      _timer = null;
      HapticFeedback.mediumImpact();
      widget.onTriggered();
    });
  }

  void _move(PointerMoveEvent event) {
    final start = _start;
    if (start != null && (event.position - start).distance > kTouchSlop) _cancel();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _start = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _begin,
      onPointerMove: _move,
      onPointerUp: (_) => _cancel(),
      onPointerCancel: (_) => _cancel(),
      child: widget.child,
    );
  }
}
