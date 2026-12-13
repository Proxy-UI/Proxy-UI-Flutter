import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'flow_motion.dart';
import 'galaxy_camera.dart';
import 'galaxy_geometry.dart';
import 'galaxy_model.dart';
import 'galaxy_view.dart';

Color routeColor(ColorScheme scheme, int index) {
  final dark = scheme.brightness == Brightness.dark;
  return switch (index % 4) {
    0 => scheme.primary,
    1 => dark ? const Color(0xFF72DDCF) : const Color(0xFF00776A),
    2 => scheme.tertiary,
    _ => dark ? const Color(0xFFFFC684) : const Color(0xFFAB5300),
  };
}

/// Each visible graph has a small named satellite near the home star.
typedef GalaxyHub = ({
  String id,
  String name,
  Color color,
  int slot,
  int density,
  bool guide,
  bool active,
  bool flowing,
});

/// World-space satellites inside the country's inner clearance. Their
/// depth relative to home changes when the camera orbits.
const hubPositions = [
  Vec3(2.35, .1, .36),
  Vec3(-1.6, 1.05, -.55),
  Vec3(-.78, 1.28, 1.83),
  Vec3(.82, -.42, -1.95),
];

double hubRadius(Projected point) => (point.scale * .19).clamp(4.5, 14.0);

int flowDensity(int recent) => switch (recent) {
  >= 60 => 2,
  >= 12 => 1,
  _ => 0,
};

/// A resolved endpoint. [lane] separates carriers that share a planet.
/// An idle pin is only a guide, never a selection.
typedef GalaxyRoute = ({
  CountrySystem system,
  NodePlanet planet,
  GalaxyHub hub,
  int density,
  int lane,
  bool guide,
  bool active,
  bool flowing,
});

typedef _Destination = ({CountrySystem system, NodePlanet planet});

/// A link ends at either a planet or its graph's satellite. The ordinary
/// upstream shares the same renderer and clock, without an intermediate hop.
typedef _Link = ({
  GalaxyHub? hub,
  _Destination? destination,
  Color color,
  int lane,
  int density,
  bool guide,
  bool active,
  bool flowing,
});

class GalaxyFlows extends StatelessWidget {
  const GalaxyFlows({
    super.key,
    required this.routes,
    required this.hubs,
    required this.showUpstream,
    required this.view,
  });

  final List<GalaxyRoute> routes;
  final List<GalaxyHub> hubs;
  final bool showUpstream;
  final GalaxyView view;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final connected = view.scene.connected;
    final current = showUpstream ? view.scene.current : null;
    final links = <_Link>[
      if (current != null)
        (
          hub: null,
          destination: current,
          color: scheme.primary,
          lane: 0,
          density: 0,
          guide: !connected,
          active: connected,
          flowing: connected,
        ),
      for (final hub in hubs)
        (
          hub: hub,
          destination: null,
          color: hub.color,
          lane: 0,
          density: hub.density,
          guide: hub.guide,
          active: hub.active,
          flowing: hub.flowing,
        ),
      for (final route in routes)
        (
          hub: route.hub,
          destination: (system: route.system, planet: route.planet),
          color: route.hub.color,
          lane: route.lane,
          density: route.density,
          guide: route.guide,
          active: route.active,
          flowing: route.flowing,
        ),
    ];
    if (links.isEmpty) return const SizedBox.shrink();
    final moving =
        !MediaQuery.disableAnimationsOf(context) &&
        links.any((link) => link.flowing);
    final tracks = _Tracks(view, links, scheme.brightness == Brightness.dark);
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
                painter: (phase) => GalaxyCurrents._(tracks, phase),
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
  _Link link,
  FlowTrail? trail,
});

/// The camera and the stream clock run independently. Both paint layers
/// share one projection per camera step, including near-plane clipping.
class _Tracks {
  _Tracks(this.view, this.links, this.dark);

  final GalaxyView view;
  final List<_Link> links;
  final bool dark;
  final _arcs = <_Arc>[];
  int _revision = -1;
  Size? _size;
  late final _trails = [
    for (final (i, link) in links.indexed)
      link.flowing ? FlowTrail(link.color, dark, i * .37, link.density) : null,
  ];

  bool same(_Tracks other) =>
      dark == other.dark &&
      view == other.view &&
      listEquals(links, other.links);

  List<_Arc> projected(Size size) {
    if (_revision == view.revision && size == _size) return _arcs;
    _revision = view.revision;
    _size = size;
    _arcs.clear();
    final camera = view.camera.project(size);
    final bounds = (Offset.zero & size).inflate(12);
    final home = camera.at(Vec3.zero);
    final homeRadius = home != null && bounds.contains(home.point)
        ? (home.scale * .26).clamp(5.0, 24.0) + 2
        : 0.0;
    for (final (index, link) in links.indexed) {
      final hub = link.hub;
      final anchor = hub == null ? Vec3.zero : hubPositions[hub.slot];
      final dest = link.destination;
      final planet = dest?.planet;
      if (planet != null &&
          (view.migrations.containsKey(planet.id) ||
              view.appeared.containsKey(planet.id))) {
        continue;
      }
      final start = dest == null ? Vec3.zero : anchor;
      final end = dest == null
          ? anchor
          : dest.system.position + dest.planet.offsetAt(view.orbitTime);
      final segment = clipWorldLine(start, end, camera, bounds);
      if (segment == null) continue;
      final source = camera.at(start);
      final startRadius = source == null || !bounds.contains(source.point)
          ? 0.0
          : dest == null || hub == null
          ? homeRadius
          : hubRadius(source) + 2;
      final target = camera.at(end);
      final visible = target != null && bounds.contains(target.point);
      final radius = !visible
          ? 0.0
          : planet == null
          ? hubRadius(target) + 2
          : (planet.size * target.scale).clamp(4.0, 14.0) + 3;
      FlowCurve? curve;
      final chord = segment.end - segment.start;
      final span = chord.distance;
      if (span > startRadius + radius + 3) {
        final delta = end - start;
        // Elevate the path above the disk. Pins sharing an endpoint bend
        // to different sides in world space, so the bend turns with the sky.
        final lift = delta.length * (dest == null ? .16 : .35);
        final side = Vec3(-delta.z, 0, delta.x).unit * (link.lane * .68);
        final peak = camera.at(start.lerp(end, .5) + Vec3(0, lift, 0) + side);
        final mid = (segment.start + segment.end) * .5;
        var control = mid;
        var weight = 1.0;
        if (peak != null && source != null && target != null) {
          final bend = peak.point - mid;
          // Keep clipped, near-plane curves within a finite visible range.
          control =
              mid +
              bend * math.min(1.0, span * .8 / math.max(1, bend.distance));
          weight = peak.depth / math.sqrt(source.depth * target.depth);
        }
        final first = control - segment.start;
        final last = segment.end - control;
        curve = FlowCurve(
          segment.start + first * (startRadius / math.max(1, first.distance)),
          control,
          segment.end - last * (radius / math.max(1, last.distance)),
          weight,
        );
      }
      _arcs.add((
        curve: curve,
        center: visible && planet != null ? target.point : null,
        radius: radius,
        link: link,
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
      final link = arc.link;
      final color = link.color;
      final alpha = link.active
          ? .85
          : link.guide
          ? .43
          : .55;
      if (arc.center case final center?) {
        canvas.drawCircle(
          center,
          arc.radius,
          paint
            ..color = color.withValues(alpha: alpha)
            ..strokeWidth = link.active ? 1.9 : 1.1,
        );
      }
      final curve = arc.curve;
      if (curve == null) continue;
      if (link.guide) {
        curve.dots(
          canvas,
          dot..color = color.withValues(alpha: alpha),
          courseWidth / 2,
        );
        continue;
      }
      canvas.drawPath(
        curve.path,
        paint
          ..strokeWidth = courseWidth + 4
          ..color = color.withValues(alpha: alpha * .11),
      );
      paint.strokeWidth = courseWidth;
      if (moving && link.flowing) {
        paint.color = color.withValues(alpha: alpha);
      } else {
        paint.color = Colors.white;
        paint.shader = ui.Gradient.linear(curve.from, curve.to, [
          color.withValues(alpha: alpha * .48),
          color.withValues(alpha: math.min(1, alpha * 1.32)),
        ]);
      }
      canvas.drawPath(curve.path, paint);
      paint.shader = null;
    }
  }

  @override
  bool shouldRepaint(_Courses old) =>
      moving != old.moving || !tracks.same(old.tracks);
}

class GalaxyCurrents extends CustomPainter {
  GalaxyCurrents._(this._tracks, this.phase)
    : super(repaint: Listenable.merge([_tracks.view, phase]));

  final _Tracks _tracks;
  final ValueListenable<double> phase;

  @override
  void paint(Canvas canvas, Size size) {
    for (final arc in _tracks.projected(size)) {
      if (arc.curve case final curve?) {
        arc.trail?.paint(canvas, curve, phase.value);
      }
    }
  }

  @override
  bool shouldRepaint(GalaxyCurrents old) =>
      phase != old.phase || !_tracks.same(old._tracks);
}
