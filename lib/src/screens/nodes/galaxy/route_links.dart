import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'flow_motion.dart';
import 'galaxy_backdrop.dart';

/// Keep the fairly expensive sky independent of the sampling cadence.
class RouteSky extends StatefulWidget {
  const RouteSky({super.key});

  @override
  State<RouteSky> createState() => _RouteSkyState();
}

class _RouteSkyState extends State<RouteSky> with WidgetsBindingObserver {
  final _cache = BackdropCache();
  final _stars = Starfield();
  int _generation = 0;
  bool _enabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = TickerMode.valuesOf(context).enabled;
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  void _sync(AppLifecycleState? state) {
    _cache.enabled =
        _enabled && (state == null || state == AppLifecycleState.resumed);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _sync(state);
    if (_enabled && state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cache.dispose();
    _stars.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, size) {
          final backdrop = _cache.of(
            size.biggest,
            scheme,
            ratio,
            () => setState(() => _generation++),
          );
          return CustomPaint(
            painter: _Sky(_stars, backdrop, scheme, _generation),
            isComplex: true,
          );
        },
      ),
    );
  }
}

class _Sky extends CustomPainter {
  const _Sky(this.stars, this.backdrop, this.scheme, this.generation);
  final Starfield stars;
  final Backdrop? backdrop;
  final ColorScheme scheme;
  final int generation;

  @override
  void paint(Canvas canvas, Size size) {
    final background = backdrop;
    if (background == null) {
      paintGround(canvas, size, scheme);
    } else {
      background.paint(canvas);
    }
    stars.paint(
      canvas,
      size,
      0,
      .6,
      0,
      dark: scheme.brightness == Brightness.dark,
      still: true,
    );
  }

  @override
  bool shouldRepaint(_Sky old) =>
      old.generation != generation ||
      old.backdrop != backdrop ||
      old.scheme != scheme;
}

/// Only successful routes give a lane weight. A long-lived stream retains a
/// thin line after its selection ages out. Dotted lanes are configuration.
typedef RouteLink = ({
  Offset from,
  Offset to,
  Color color,
  double weight,
  bool active,
  bool flowing,
  bool guide,
});

Color routeColor(ColorScheme scheme, int index) {
  final dark = scheme.brightness == Brightness.dark;
  return switch (index % 4) {
    0 => scheme.primary,
    1 => scheme.tertiary,
    2 => dark ? const Color(0xFF72DDCF) : const Color(0xFF00776A),
    _ => dark ? const Color(0xFFFFC684) : const Color(0xFFAB5300),
  };
}

extension _Lane on RouteLink {
  double get width => 1.4 + 5.6 * weight;

  FlowCurve get curve {
    final mid = (from.dx + to.dx) / 2;
    return FlowCurve(from, Offset(mid, from.dy), Offset(mid, to.dy), to);
  }
}

class RouteTrails extends CustomPainter {
  RouteTrails(this.links, this.dark, this.phase) : super(repaint: phase);

  final List<RouteLink> links;
  final bool dark;
  final ValueListenable<double> phase;
  late final _trails = [
    for (final (index, link) in links.indexed)
      if (link.flowing)
        (link.curve, FlowTrail(link.color, link.width, dark, index * .37)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    for (final (curve, trail) in _trails) {
      trail.paint(canvas, curve, phase.value);
    }
  }

  @override
  bool shouldRepaint(RouteTrails old) =>
      old.dark != dark || old.phase != phase || !listEquals(old.links, links);
}

class RouteLinks extends CustomPainter {
  const RouteLinks(
    this.links,
    this.home,
    this.accent,
    this.dark, {
    required this.still,
  });

  final bool still;

  final List<RouteLink> links;
  final Offset home;
  final Color accent;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final base = math.min(size.width, size.height);
    final ring = Paint()..style = PaintingStyle.stroke;
    for (final scale in [.14, .29, .48, .72, 1.01, 1.36]) {
      final radius = base * scale;
      ring.color = accent.withValues(alpha: dark ? .095 : .105);
      canvas.drawCircle(home, radius, ring);
      if (radius > 56) {
        final position = home + Offset.fromDirection(scale * 4 - 2, radius);
        canvas.drawCircle(
          position,
          1.8,
          Paint()..color = accent.withValues(alpha: .38),
        );
      }
    }

    final stroke = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final link in links) {
      final a = link.from, b = link.to;
      final dx = b.dx - a.dx;
      final curve = link.curve;
      if (link.guide) {
        curve.dots(
          canvas,
          Paint()..color = link.color.withValues(alpha: .38),
          1.3,
        );
        continue;
      }
      final path = curve.path;
      final width = link.width;
      final color = link.color;
      final opacity = link.active ? .70 : .42;
      canvas.drawPath(
        path,
        stroke
          ..strokeWidth = width + 7
          ..color = color.withValues(alpha: opacity * .105),
      );
      canvas.drawPath(
        path,
        stroke
          ..strokeWidth = width
          ..color = color.withValues(alpha: opacity),
      );

      if (link.flowing && !still) continue;
      // The midpoint of this symmetric cubic is the chord midpoint.
      final direction = math.atan2(2 * (b.dy - a.dy), dx);
      final center = (a + b) * .5;
      final size = 4 + link.weight * 2;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(direction);
      canvas.drawPath(
        Path()
          ..moveTo(-size * .5, -size)
          ..lineTo(size * .65, 0)
          ..lineTo(-size * .5, size),
        stroke
          ..strokeWidth = 2.3
          ..strokeJoin = StrokeJoin.round
          ..color = dark ? Colors.white : color,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(RouteLinks old) =>
      old.still != still ||
      old.home != home ||
      old.accent != accent ||
      old.dark != dark ||
      !listEquals(old.links, links);
}
