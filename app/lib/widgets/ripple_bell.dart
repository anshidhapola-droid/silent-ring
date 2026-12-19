import 'package:flutter/material.dart';

/// A bell with two white rings rippling outwards (design §5.9 Motion): each scales 0.8 → 2.0
/// while fading 1 → 0 over 1.8 s, the second staggered by 0.9 s. Static when [animate] is false
/// ("Remove animations").
class RippleBell extends StatefulWidget {
  const RippleBell({super.key, this.size = 170, this.animate = true});

  final double size;
  final bool animate;

  @override
  State<RippleBell> createState() => _RippleBellState();
}

class _RippleBellState extends State<RippleBell> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _controller.repeat();
  }

  @override
  void didUpdateWidget(RippleBell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.animate && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ringSize = widget.size * 0.6;
    return Semantics(
      label: 'Doorbell',
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) => Stack(
            alignment: Alignment.center,
            children: [
              if (widget.animate) ...[
                _ring(ringSize, _controller.value),
                _ring(ringSize, (_controller.value + 0.5) % 1.0),
              ] else
                _ring(ringSize, 0.25),
              child!,
            ],
          ),
          child: ExcludeSemantics(
            child: Text('🔔', style: TextStyle(fontSize: widget.size * 0.38), textScaler: TextScaler.noScaling),
          ),
        ),
      ),
    );
  }

  Widget _ring(double size, double t) {
    final curved = Curves.easeOut.transform(t);
    return Opacity(
      opacity: 1 - curved,
      child: Transform.scale(
        scale: 0.8 + 1.2 * curved,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 4),
          ),
        ),
      ),
    );
  }
}
