import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// One clock for all visible streams. Only the transparent trails repaint on
/// each tick. The diagram, labels and the projected sky can stay composited.
class FlowMotion extends StatefulWidget {
  const FlowMotion({
    super.key,
    required this.painter,
    required this.camera,
    required this.visible,
  });

  final CustomPainter Function(ValueListenable<double> phase) painter;
  final Listenable camera;
  final bool Function() visible;

  @override
  State<FlowMotion> createState() => _FlowMotionState();
}

class _FlowMotionState extends State<FlowMotion> with WidgetsBindingObserver {
  // A vsync ticker would request 120–144 frames/s for a slow-moving trail.
  // Timer ticks skip missed periods. Only the paint listener requests a frame.
  static const _interval = Duration(
    microseconds: Duration.microsecondsPerSecond ~/ 30,
  );
  final _phase = ValueNotifier<double>(0);
  Timer? _timer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.camera.addListener(_cameraChanged);
  }

  @override
  void didUpdateWidget(FlowMotion old) {
    super.didUpdateWidget(old);
    if (old.camera != widget.camera) {
      old.camera.removeListener(_cameraChanged);
      widget.camera.addListener(_cameraChanged);
    }
    _cameraChanged();
  }

  void _cameraChanged() => _sync(WidgetsBinding.instance.lifecycleState);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync(state);

  void _sync(AppLifecycleState? state) {
    final play =
        _visible &&
        (state == null || state == AppLifecycleState.resumed) &&
        widget.visible();
    if (play == (_timer != null)) return;
    if (!play) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    final start = _phase.value;
    _timer = Timer.periodic(_interval, (timer) {
      _phase.value = (start + timer.tick / 48) % 1;
    });
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(
        key: const Key('route-motion'),
        willChange: true,
        painter: widget.painter(_phase),
      ),
    ),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.camera.removeListener(_cameraChanged);
    _timer?.cancel();
    _phase.dispose();
    super.dispose();
  }
}

/// Traffic changes how many lights pass, never the weight of the course.
const courseWidth = 1.6;

/// A world-space quadratic projects to a rational quadratic. The same
/// conic and weight drive both the painted line and the travelling lights.
class FlowCurve {
  FlowCurve(this.from, this.control, this.to, this.weight);

  final Offset from, control, to;
  final double weight;

  late final path = Path()
    ..moveTo(from.dx, from.dy)
    ..conicTo(control.dx, control.dy, to.dx, to.dy, weight);

  late final length =
      ((control - from).distance +
          (to - control).distance +
          (to - from).distance) *
      .5;

  Offset at(double t) {
    final u = 1 - t;
    final p = u * u, q = 2 * weight * u * t, r = t * t;
    final sum = p + q + r;
    return Offset(
      (p * from.dx + q * control.dx + r * to.dx) / sum,
      (p * from.dy + q * control.dy + r * to.dy) / sum,
    );
  }

  void dots(Canvas canvas, Paint paint, double radius) {
    final steps = (length / 7).ceil().clamp(1, 240);
    for (var i = 0; i < steps; i++) {
      canvas.drawCircle(at(i / steps), radius, paint);
    }
  }
}

/// Travelling, tapered pulses. A second head enters before the previous one
/// reaches its destination, even on short links mostly hidden by the orbs.
class FlowTrail {
  FlowTrail(Color color, bool dark, this.offset, this.density)
    : _glow = Paint()..color = color.withValues(alpha: dark ? .34 : .24),
      _core = Paint()..color = Colors.white,
      _radius = 1.9,
      _tail = List.generate(8, (i) {
        final f = (i + 1) / 8;
        return Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = (courseWidth * .72 + 1.3) * (.32 + .68 * f)
          ..color = Color.lerp(
            color,
            Colors.white,
            .26 + .74 * f,
          )!.withValues(alpha: f * (dark ? .96 : .92));
      }, growable: false);

  final double offset;
  final int density;
  final double _radius;
  final Paint _glow, _core;
  final List<Paint> _tail;

  void paint(Canvas canvas, FlowCurve curve, double phase) {
    final count = (curve.length / 150).ceil().clamp(2, 4) + density;
    final step =
        math.min(.60 / count, 65 / math.max(1, curve.length)) / _tail.length;
    final start = (phase * count + offset) % 1;
    for (var head = 0; head <= count; head++) {
      final t = (head + start) / count;
      // Carry a departing tail past the phase wrap, instead of making
      // the entire stroke vanish as its head reaches the destination.
      if (t - step * _tail.length >= 1) break;
      var point = curve.at(math.min(1, t));
      final tip = point;
      for (var i = 0; i < _tail.length; i++) {
        final next = t - step * (i + 1);
        if (next < 0) break;
        if (next >= 1) continue;
        final end = curve.at(next);
        canvas.drawLine(point, end, _tail[_tail.length - 1 - i]);
        point = end;
      }
      if (t >= 1) continue;
      canvas.drawCircle(tip, _radius * 2.15, _glow);
      canvas.drawCircle(tip, _radius, _core);
    }
  }
}
