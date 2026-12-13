/// Where the galaxy is seen from: a camera orbiting a target on the disk, in
/// true perspective, easing smoothly between framings.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/painting.dart' show EdgeInsets;

import 'galaxy_model.dart';

/// One projected point.
typedef Projected = ({Offset point, double scale, double depth});

/// The view of one frame: world points to screen points.
class Projection {
  Projection({
    required this.eye,
    required Vec3 target,
    required this.center,
    required this.focal,
  }) : forward = (target - eye).unit,
       right = (target - eye).unit.cross(const Vec3(0, 1, 0)).unit,
       up = (target - eye).unit
           .cross(const Vec3(0, 1, 0))
           .unit
           .cross((target - eye).unit);

  final Vec3 eye;
  final Vec3 forward;
  final Vec3 right;
  final Vec3 up;
  final Offset center;

  /// Focal length in pixels.
  final double focal;

  /// [p] on screen, or null behind the camera.
  Projected? at(Vec3 p) {
    final v = p - eye;
    final depth = v.dot(forward);
    if (depth < 0.2) return null;
    final s = focal / depth;
    return (
      point: Offset(center.dx + v.dot(right) * s, center.dy - v.dot(up) * s),
      scale: s,
      depth: depth,
    );
  }
}

/// The camera, with goals it eases towards.
class GalaxyCamera {
  /// Turn of the disk around its axis. The default faces East Asia, where
  /// most of this app's users are, towards the viewer.
  double yaw = defaultYaw;

  /// Elevation above the disk plane, in radians.
  double tilt = _defaultTilt;

  /// Distance from the target.
  double distance = 24;

  Vec3 target = Vec3.zero;

  double goalTilt = _defaultTilt;
  double goalDistance = 24;
  Vec3 goalTarget = Vec3.zero;

  /// Yaw speed left over from a fling, decaying.
  double spin = 0;

  // Keep pointer movement separate from the user's drag angle. When the
  // pointer leaves the sky the camera returns to that exact orientation.
  Offset _look = Offset.zero;
  Offset _aim = Offset.zero;
  double _turn = 0;
  double? _beforeFocus;
  double _turnTo(double angle) {
    final delta = angle - yaw;
    return math.atan2(math.sin(delta), math.cos(delta));
  }

  double get heading => yaw + _look.dx;
  double get elevation => tilt + _look.dy;

  void lookAt(Offset? cursor, Size size) {
    final viewport = _viewport(size);
    if (cursor == null || !viewport.contains(cursor)) {
      _aim = Offset.zero;
      return;
    }
    final local = cursor - viewport.center;
    _aim = Offset(
      -.25 * local.dx / viewport.width,
      .14 * local.dy / viewport.height,
    );
  }

  // Hold a small target still while the user clicks it.
  void hold() => _aim = _look;

  /// The distance that frames every system.
  double fitDistance = 24;

  /// What the whole-galaxy framing looks at.
  Vec3 home = Vec3.zero;

  /// The resting elevation; higher on a portrait screen so the disk fills
  /// its height.
  double restTilt = _defaultTilt;

  static const double defaultYaw = galaxyAzimuth;
  static const double _defaultTilt = .57;

  /// One turn every eight minutes.
  static const double driftSpeed = math.pi * 2 / 480;

  /// The part of the canvas covered by controls floating over it; the
  /// galaxy is framed and centred in what is left.
  EdgeInsets inset = EdgeInsets.zero;

  Rect _viewport(Size size) {
    final rect = inset.deflateRect(Offset.zero & size);
    return rect.isEmpty ? Offset.zero & size : rect;
  }

  /// Fit [radius] world units of disk on a canvas of [canvas] size. The
  /// toolbar covers part of it, so the disk is framed a little inside.
  void fit(double radius, Size canvas) {
    if (canvas.isEmpty) return;
    final size = _viewport(canvas).size;
    restTilt = size.height > size.width * 1.2 ? .82 : _defaultTilt;
    final focal = _focal(size);
    final across =
        radius * focal / (size.width * (size.height > size.width ? .565 : .51));
    final deep = radius * math.sin(restTilt) * focal / (size.height * 0.39);
    fitDistance = math.max(8.0, math.max(across, deep) + radius * .36);
  }

  /// A deliberate reset also restores the original viewing angle.
  void reset() {
    spin = 0;
    _aim = Offset.zero;
    _beforeFocus = defaultYaw;
    overview();
  }

  /// Closing a detail panel returns the user to their original orbit.
  void overview() {
    if (_beforeFocus case final angle?) {
      _turn = _turnTo(angle);
      _beforeFocus = null;
    }
    goalTarget = home;
    goalDistance = fitDistance;
    goalTilt = restTilt;
  }

  /// Ease to frame [point] from [closeness] away.
  void focus(Vec3 point, double closeness) {
    spin = 0;
    _aim = Offset.zero;
    // Approach from the nearer side, taking the short way around the disk.
    _beforeFocus ??= yaw;
    _turn = (point.x == 0 && point.z == 0)
        ? 0
        : _turnTo(math.atan2(point.x, point.z)).clamp(-.62, .62);
    goalTarget = point;
    goalDistance = closeness;
  }

  /// Orbit by a drag of [dx], [dy] pixels.
  void drag(double dx, double dy) {
    yaw = heading - dx * 0.006;
    goalTilt = (elevation + dy * 0.004).clamp(0.18, 1.35);
    tilt = goalTilt;
    _aim = _look = Offset.zero;
    _turn = 0;
  }

  /// Zoom by [factor] (above one: closer).
  void zoom(double factor) {
    goalDistance = (goalDistance / factor).clamp(2.4, fitDistance * 1.8);
  }

  /// Advance by [dt] seconds; [drifting] turns the disk slowly.
  void step(double dt, {required bool drifting}) {
    final ease = 1 - math.exp(-dt * 5.5);
    if (_look != _aim) {
      _look = _aim + (_look - _aim) * math.exp(-dt * 11);
      if ((_aim - _look).distanceSquared < 1e-8) _look = _aim;
    }
    if (_turn != 0) {
      final turn = _turn.abs() < 1e-4 ? _turn : _turn * ease;
      yaw += turn;
      _turn -= turn;
    }
    tilt += (goalTilt - tilt) * ease;
    distance += (goalDistance - distance) * ease;
    target = target.lerp(goalTarget, ease);
    yaw += spin * dt;
    spin *= math.exp(-dt * 2.4);
    if (spin.abs() < 0.002) spin = 0;
    if (drifting) yaw += driftSpeed * dt;
  }

  void skipMotion() {
    yaw += _turn;
    spin = _turn = 0;
    _aim = _look = Offset.zero;
    tilt = goalTilt;
    distance = goalDistance;
    target = goalTarget;
  }

  /// Whether it has arrived and nothing turns it (drift aside).
  bool get settled =>
      spin == 0 &&
      _turn == 0 &&
      _aim == _look &&
      (goalTilt - tilt).abs() < 1e-4 &&
      (goalDistance - distance).abs() < 1e-3 &&
      (goalTarget - target).length < 1e-3;

  /// A wider field of view gives the near side room to move against the
  /// far side. Keep the camera outside the outer orbit at overview zoom.
  static double _focal(Size size) => size.shortestSide * .96;

  /// This frame's projection for a canvas of [size].
  Projection project(Size size) {
    final viewport = _viewport(size);
    final eye =
        target +
        Vec3(
              math.cos(elevation) * math.sin(heading),
              math.sin(elevation),
              math.cos(elevation) * math.cos(heading),
            ) *
            distance;
    return Projection(
      eye: eye,
      target: target,
      center: Offset(viewport.center.dx, viewport.top + viewport.height * .45),
      focal: _focal(viewport.size),
    );
  }
}
