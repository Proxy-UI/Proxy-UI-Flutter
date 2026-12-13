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
    this.camera,
    this.visible,
  });

  final CustomPainter Function(ValueListenable<double> phase) painter;
  final Listenable? camera;
  final bool Function()? visible;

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
    widget.camera?.addListener(_cameraChanged);
  }

  @override
  void didUpdateWidget(FlowMotion old) {
    super.didUpdateWidget(old);
    if (old.camera != widget.camera) {
      old.camera?.removeListener(_cameraChanged);
      widget.camera?.addListener(_cameraChanged);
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
        (widget.visible?.call() ?? true);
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
    widget.camera?.removeListener(_cameraChanged);
    _timer?.cancel();
    _phase.dispose();
    super.dispose();
  }
}

/// A cubic shared by the stationary line and moving light. Evaluating the
/// polynomial keeps path measurement and extraction out of every frame.
class FlowCurve {
  FlowCurve(this.from, this.a, this.b, this.to);

  final Offset from, a, b, to;

  late final path = Path()
    ..moveTo(from.dx, from.dy)
    ..cubicTo(a.dx, a.dy, b.dx, b.dy, to.dx, to.dy);

  late final length =
      ((a - from).distance +
          (b - a).distance +
          (to - b).distance +
          (to - from).distance) *
      .5;

  Offset at(double t) {
    final u = 1 - t;
    final p = u * u * u, q = 3 * u * u * t, r = 3 * u * t * t, s = t * t * t;
    return Offset(
      p * from.dx + q * a.dx + r * b.dx + s * to.dx,
      p * from.dy + q * a.dy + r * b.dy + s * to.dy,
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
  FlowTrail(Color color, double width, bool dark, this.offset)
    : _glow = Paint()..color = color.withValues(alpha: dark ? .34 : .24),
      _core = Paint()..color = Colors.white,
      _radius = 1.65 + width * .28,
      _tail = List.generate(8, (i) {
        final f = (i + 1) / 8;
        return Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = (width * .72 + 1.6) * (.32 + .68 * f)
          ..color = Color.lerp(
            color,
            Colors.white,
            .26 + .74 * f,
          )!.withValues(alpha: f * (dark ? .96 : .92));
      }, growable: false);

  final double offset;
  final double _radius;
  final Paint _glow, _core;
  final List<Paint> _tail;

  void paint(Canvas canvas, FlowCurve curve, double phase) {
    final count = (curve.length / 132).ceil().clamp(2, 5);
    final step =
        math.min(.60 / count, 65 / math.max(1, curve.length)) / _tail.length;
    final start = (phase + offset) % 1;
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
