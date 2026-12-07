import 'dart:math';

// Keep Material available on the supported older Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// 누르는 동안 살짝 눌려 들어간다. 탭 처리는 자식 위젯이 그대로 맡는다.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child});
  final Widget child;
  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool down = false;
  void press(bool value) {
    if (down != value) setState(() => down = value);
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => press(true),
        onPointerUp: (_) => press(false),
        onPointerCancel: (_) => press(false),
        child: AnimatedScale(
          scale: down ? .96 : 1,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: widget.child,
        ),
      );
}

enum ActionState { idle, busy, done }

/// 대기 → 처리 중 → 완료로 모양이 바뀌는 주 버튼.
class ActionButton extends StatelessWidget {
  const ActionButton({
    super.key,
    required this.state,
    required this.label,
    required this.busyLabel,
    required this.doneLabel,
    required this.onPressed,
  });
  final ActionState state;
  final String label, busyLabel, doneLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final child = switch (state) {
      ActionState.idle => Text(label),
      ActionState.busy => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                  strokeWidth: 2.4, color: Colors.white),
            ),
            const SizedBox(width: 10),
            Text(busyLabel),
          ],
        ),
      ActionState.done => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_rounded, size: 20),
            const SizedBox(width: 8),
            Text(doneLabel),
          ],
        ),
    };
    return PressScale(
      child: FilledButton(
        // 처리 중에도 색이 흐려지지 않게 두고 중복 입력만 막는다.
        onPressed: state == ActionState.idle ? onPressed : () {},
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(scale: animation, child: child),
          ),
          child: KeyedSubtree(key: ValueKey(state), child: child),
        ),
      ),
    );
  }
}

/// [count]가 늘 때마다 좌우로 한 번 흔든다.
class Shake extends StatelessWidget {
  const Shake({super.key, required this.count, required this.child});
  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: count.toDouble()),
        duration: const Duration(milliseconds: 360),
        child: child,
        builder: (_, value, child) => Transform.translate(
          offset: Offset(sin(value * pi * 6) * 7, 0),
          child: child,
        ),
      );
}
