import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'flow_motion.dart';
import 'galaxy_geometry.dart';
import 'galaxy_model.dart';
import 'galaxy_view.dart';

/// A resolved catalogue endpoint. [lane] separates simultaneous graphs that
/// use the same planet. An idle pin is only a guide, never a selection.
typedef GalaxyRoute = ({
  CountrySystem system,
  NodePlanet planet,
  Color color,
  double weight,
  int lane,
  bool guide,
  bool active,
  bool flowing,
});

class GalaxyFlows extends StatelessWidget {
  const GalaxyFlows({super.key, required this.routes, required this.view});

  final List<GalaxyRoute> routes;
  final GalaxyView view;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final moving =
        !MediaQuery.disableAnimationsOf(context) &&
        routes.any((route) => route.flowing);
    final tracks = _Tracks(view, routes, dark);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              key: const Key('galaxy-routes'),
              painter: _Courses(tracks, moving),
            ),
          ),
          if (moving)
            LayoutBuilder(
              builder: (context, bounds) => FlowMotion(
                camera: view,
                visible: () => tracks
                    .projected(bounds.biggest)
                    .any((arc) => arc.curve != null && arc.trail != null),
                painter: (phase) => _Currents(tracks, phase),
              ),
            ),
        ],
      ),
    );
  }
}

typedef _Arc = ({
  FlowCurve? curve,
  Offset? center,
  double radius,
  GalaxyRoute route,
  FlowTrail? trail,
});

double _width(GalaxyRoute route) => 1.2 + 2.6 * route.weight;

/// The camera and the stream clock run independently. Both paint layers
/// share one projection per camera step, including near-plane clipping.
class _Tracks {
  _Tracks(this.view, this.routes, this.dark);

  final GalaxyView view;
  final List<GalaxyRoute> routes;
  final bool dark;
  final _arcs = <_Arc>[];
  int _revision = -1;
  Size? _size;
  late final _trails = [
    for (final (i, route) in routes.indexed)
      route.flowing
          ? FlowTrail(route.color, _width(route), dark, i * .37)
          : null,
  ];

  bool same(_Tracks other) =>
      dark == other.dark &&
      view == other.view &&
      listEquals(routes, other.routes);

  List<_Arc> projected(Size size) {
    if (_revision == view.revision && size == _size) return _arcs;
    _revision = view.revision;
    _size = size;
    _arcs.clear();
    final camera = view.camera.project(size);
    final bounds = (Offset.zero & size).inflate(12);
    final home = camera.at(Vec3.zero);
    final startRadius = home != null && bounds.contains(home.point)
        ? (home.scale * .26).clamp(5.0, 24.0) + 2
        : 0.0;
    for (final (index, route) in routes.indexed) {
      final planet = route.planet;
      if (view.migrations.containsKey(planet.id) ||
          view.appeared.containsKey(planet.id)) {
        continue;
      }
      final world = route.system.position + planet.offsetAt(view.orbitTime);
      final segment = clipWorldLine(Vec3.zero, world, camera, bounds);
      if (segment == null) continue;
      final target = camera.at(world);
      final visible = target != null && bounds.contains(target.point);
      final radius = visible
          ? (planet.size * target.scale).clamp(4.0, 14.0) + 3 + route.weight * 3
          : 0.0;
      final delta = segment.end - segment.start;
      final length = delta.distance;
      FlowCurve? curve;
      if (length > startRadius + radius + 5) {
        final unit = delta / length;
        final from = segment.start + unit * startRadius;
        final to = segment.end - unit * radius;
        final normal = Offset(unit.dy, -unit.dx);
        final bend = normal * (math.min(62.0, length * .21) + route.lane * 18);
        curve = FlowCurve(
          from,
          Offset.lerp(from, to, 1 / 3)! + bend,
          Offset.lerp(from, to, 2 / 3)! + bend,
          to,
        );
      }
      _arcs.add((
        curve: curve,
        center: visible ? target.point : null,
        radius: radius,
        route: route,
        trail: _trails[index],
      ));
    }
    return _arcs;
  }
}

class _Courses extends CustomPainter {
  _Courses(this.tracks, this.moving) : super(repaint: tracks.view);

  final _Tracks tracks;
  final bool moving;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final dot = Paint();
    for (final arc in tracks.projected(size)) {
      final route = arc.route;
      final color = route.color;
      final width = _width(route);
      final alpha = route.active
          ? .84
          : route.guide
          ? .36
          : .5;
      if (arc.center case final center?) {
        canvas.drawCircle(
          center,
          arc.radius,
          paint
            ..color = color.withValues(alpha: alpha)
            ..strokeWidth = route.active ? 2.2 : 1.2,
        );
      }
      final curve = arc.curve;
      if (curve == null) continue;
      if (route.guide) {
        curve.dots(canvas, dot..color = color.withValues(alpha: alpha), 1.0);
        continue;
      }
      canvas.drawPath(
        curve.path,
        paint
          ..strokeWidth = width + 6
          ..color = color.withValues(alpha: alpha * .15),
      );
      canvas.drawPath(
        curve.path,
        paint
          ..strokeWidth = width
          ..color = color.withValues(alpha: alpha),
      );
      if ((!moving || !route.flowing) && curve.length >= 32) {
        final tip = curve.at(.56);
        final direction = (curve.to - curve.from).direction;
        paint
          ..strokeWidth = 1.8
          ..color = tracks.dark ? Colors.white : color;
        for (final angle in [-.66, .66]) {
          canvas.drawLine(
            tip,
            tip - Offset.fromDirection(direction + angle, 6),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Courses old) =>
      moving != old.moving || !tracks.same(old.tracks);
}

class _Currents extends CustomPainter {
  _Currents(this.tracks, this.phase)
    : super(repaint: Listenable.merge([tracks.view, phase]));

  final _Tracks tracks;
  final ValueListenable<double> phase;

  @override
  void paint(Canvas canvas, Size size) {
    for (final arc in tracks.projected(size)) {
      if (arc.curve case final curve?) {
        arc.trail?.paint(canvas, curve, phase.value);
      }
    }
  }

  @override
  bool shouldRepaint(_Currents old) =>
      phase != old.phase || !tracks.same(old.tracks);
}
