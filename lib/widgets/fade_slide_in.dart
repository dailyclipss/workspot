import 'package:flutter/material.dart';

/// Fades and lifts its child in once when first built. [index] staggers
/// list items slightly so a list "settles" instead of popping in.
class FadeSlideIn extends StatelessWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = 18,
  });

  /// Distance (logical px) the child travels while fading in.
  final double offset;

  final Widget child;
  final int index;

  @override
  Widget build(BuildContext context) {
    final extra = index > 8 ? 8 : index;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 320 + extra * 55),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * offset),
          child: child,
        ),
      ),
    );
  }
}
