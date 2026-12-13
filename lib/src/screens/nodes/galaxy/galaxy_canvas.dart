/// The interactive galaxy: drag to orbit, scroll or pinch to zoom, click a
/// country or a node to inspect it, arrows and Enter from the keyboard.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../../theme/app_theme.dart';
import 'flag_atlas.dart';
import 'galaxy_backdrop.dart';
import 'galaxy_flows.dart';
import 'galaxy_geometry.dart';
import 'galaxy_model.dart';
import 'galaxy_painter.dart';
import 'galaxy_view.dart';
import 'planet_atlas.dart';

/// Camera commands from outside the canvas.
class GalaxyController {
  _GalaxyCanvasState? _state;

  /// Back to the whole galaxy, as it was first framed.
  void reset() => _state?._reset();
}

class GalaxyCanvas extends StatefulWidget {
  const GalaxyCanvas({
    super.key,
    required this.scene,
    required this.text,
    required this.selected,
    required this.onSelect,
    this.controller,
    this.semanticLabel,
    this.inset = EdgeInsets.zero,
    this.showUpstream = true,
    this.routes = const [],
    this.hubs = const [],
    this.onHub,
  });

  final GalaxyScene scene;
  final bool showUpstream;
  final List<GalaxyRoute> routes;
  final List<GalaxyHub> hubs;
  final ValueChanged<String>? onHub;

  /// The part of the canvas covered by controls floating over it.
  final EdgeInsets inset;
  final GalaxyText text;

  /// The selected body: [homeId], a system id or a node id.
  final String? selected;
  final ValueChanged<String?> onSelect;
  final GalaxyController? controller;
  final String? semanticLabel;

  @override
  State<GalaxyCanvas> createState() => _GalaxyCanvasState();
}

class _GalaxyCanvasState extends State<GalaxyCanvas>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final GalaxyView _view = GalaxyView();
  final LabelCache _labels = LabelCache();
  final Starfield _stars = Starfield();
  final BackdropCache _backdrop = BackdropCache();
  final PlanetAtlas _planets = PlanetAtlas();
  final GalaxyGeometry _geometry = GalaxyGeometry();
  final FocusNode _focus = FocusNode(debugLabel: 'galaxy');
  late final Ticker _frameTicker;
  Duration _last = Duration.zero;
  double _touched = 0;
  bool _foreground = true;
  bool _enabled = false;
  double _pinch = 1;
  double _fittedReach = 0;
  Size _canvas = Size.zero;

  // Coalesce consecutive input events without running a clock while a
  // finger or pointer is held still.
  bool get _receivingInput =>
      _frameTicker.isActive && _view.time - _touched < .12;

  @override
  void initState() {
    super.initState();
    _frameTicker = createTicker(_onTick);
    widget.controller?._state = this;
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _view.selected = widget.selected;
    _view.camera.inset = widget.inset;
    _view.update(widget.scene);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context);
    if (still != _view.still) {
      _view.still = still;
      if (still) _stopFrames();
      WidgetsBinding.instance.addPostFrameCallback((_) => _wake());
    }
    _syncActivity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncActivity();
  }

  void _syncActivity() {
    final enabled =
        _foreground &&
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    if (enabled == _enabled) return;
    _enabled = enabled;
    _planets.enabled = enabled;
    _backdrop.enabled = enabled;
    if (enabled) {
      FlagAtlas.instance.addListener(_wake);
      _wake();
    } else {
      _stopFrames();
      _geometry.dispose();
      FlagAtlas.instance.removeListener(_wake);
      _labels.dispose();
    }
  }

  @override
  void didUpdateWidget(GalaxyCanvas old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?._state = null;
      widget.controller?._state = this;
    }
    if (old.text != widget.text) _labels.dispose();
    if (!identical(old.scene, widget.scene)) {
      _view.update(widget.scene, animate: _receivingInput);
      final reach = widget.scene.reach;
      if ((reach - _fittedReach).abs() > 0.5) _refit();
      _wake();
    }
    if (old.inset != widget.inset) {
      _view.camera.inset = widget.inset;
      _refit();
      _wake();
    }
    if (old.selected != widget.selected) {
      _focusOn(widget.selected);
    } else if (old.scene != widget.scene && widget.selected != null) {
      // A late catalogue or a country lookup can move the inspected node.
      final at = _view.positionOf(widget.selected!);
      if (at != null) {
        _view.camera.goalTarget = at;
        if (!_frameTicker.isActive) _view.camera.skipMotion();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FlagAtlas.instance.removeListener(_wake);
    if (widget.controller?._state == this) widget.controller?._state = null;
    _stopFrames();
    _frameTicker.dispose();
    _focus.dispose();
    _view.dispose();
    _labels.dispose();
    _backdrop.dispose();
    _stars.dispose();
    _planets.dispose();
    _geometry.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    if (!_enabled) return;
    final seconds = (elapsed - _last).inMicroseconds / 1e6;
    final dt = seconds.clamp(0.0, 0.05);
    _last = elapsed;
    _view.time += seconds;
    final camera = _view.camera;
    if (_view.selected case final id?) {
      final at = _view.positionOf(id);
      if (at != null) camera.goalTarget = at;
    } else if (_receivingInput) {
      _view.motionTime += dt;
    }
    camera.step(dt);
    _view.expireTransitions();
    _view.tick();
    if (!_receivingInput && camera.settled && !_view.busy) {
      _frameTicker.stop();
    }
  }

  /// Asset completion, metadata and visibility changes draw once. Only a
  /// gesture or a focus command can start the interaction ticker.
  void _wake() {
    if (mounted && _enabled && !_frameTicker.isActive) _view.tick();
  }

  void _stopFrames() {
    _frameTicker.stop();
    _view.clearTransitions();
    _view.camera.skipMotion();
  }

  void _touch() {
    if (!_enabled || _view.still) {
      _view.camera.skipMotion();
      _wake();
      return;
    }
    _touched = _view.time;
    if (_frameTicker.isActive) return;
    _last = Duration.zero;
    _frameTicker.start();
  }

  void _refit() {
    final scene = _view.scene;
    _fittedReach = scene.reach;
    final camera = _view.camera
      ..home = scene.isEmpty ? Vec3.zero : scene.center
      ..fit(scene.isEmpty ? 6.0 : scene.radius, _canvas);
    if (_view.selected == null) {
      camera.overview();
    } else if (!_frameTicker.isActive) {
      _frameSelection(_view.selected);
    }
    if (!_frameTicker.isActive) camera.skipMotion();
  }

  void _frameSelection(String? id) {
    final camera = _view.camera;
    if (id == null) {
      camera.overview();
    } else if (id == homeId) {
      camera.focus(Vec3.zero, camera.fitDistance * 0.55);
    } else {
      final at = _view.positionOf(id);
      if (at == null) return;
      final system = _view.scene.systemOf(id);
      camera.focus(at, system != null ? 3.6 + system.extent * 3.4 : 3.0);
    }
  }

  void _focusOn(String? id) {
    _view.selected = id;
    _frameSelection(id);
    _touch();
  }

  void _zoom(double factor) {
    _view.camera.zoom(factor);
    _touch();
  }

  void _reset() {
    widget.onSelect(null);
    _view.camera.reset();
    _touch();
  }

  void _tap(Offset point) {
    _focus.requestFocus();
    final hit = _view.hitAt(point);
    if (hit?.graphId case final id?) {
      widget.onHub?.call(id);
    } else {
      widget.onSelect(hit?.id);
    }
  }

  void _hover(Offset? point) {
    final id = point == null ? null : _view.hitAt(point)?.id;
    final changed = id != _view.hovered;
    if (changed) {
      setState(() => _view.hovered = id);
    }
    if (!_view.still && _view.selected == null) {
      if (id == null) {
        _view.camera.lookAt(point, _canvas);
      } else {
        _view.camera.hold();
      }
    }
    if (!_view.camera.settled) {
      _touch();
    } else if (changed) {
      _wake();
    }
  }

  List<String> get _order => [
    homeId,
    for (final hub in widget.hubs) 'graph:${hub.id}',
    for (final system in _view.scene.systems) ...[
      system.id,
      for (final planet in system.planets) planet.id,
    ],
  ];

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final order = _order;
    final key = event.logicalKey;
    final at = order.indexOf(_view.focused ?? _view.selected ?? '');
    void mark(String id) {
      setState(() => _view.focused = id);
      _touch();
    }

    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown) {
      mark(order[(at + 1) % order.length]);
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp) {
      mark(order[(at - 1 + order.length) % order.length]);
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space) {
      final id = _view.focused;
      final hub = widget.hubs
          .where((hub) => 'graph:${hub.id}' == id)
          .firstOrNull;
      if (hub != null) {
        widget.onHub?.call(hub.id);
      } else {
        widget.onSelect(at < 0 ? order.first : id);
      }
    } else if (key == LogicalKeyboardKey.escape && _view.selected != null) {
      widget.onSelect(null);
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      _zoom(1.25);
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _zoom(1 / 1.25);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = GalaxyPalette(
      scheme: theme.colorScheme,
      status: StatusColors.of(context),
      ratio: MediaQuery.devicePixelRatioOf(context),
      text: theme.textTheme.bodySmall ?? const TextStyle(),
    );
    _planets.palette(palette.scheme);
    return LayoutBuilder(
      builder: (context, constraints) {
        final canvas = constraints.biggest;
        if (canvas != _canvas) {
          _canvas = canvas;
          _refit();
        }
        return Semantics(
          label: widget.semanticLabel,
          child: Focus(
            focusNode: _focus,
            onKeyEvent: _key,
            child: Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) {
                  final dy = event.scrollDelta.dy;
                  _zoom(math.pow(1.0018, -dy).toDouble());
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: (_) {
                  _pinch = 1;
                  _view.camera.spin = 0;
                  _touch();
                },
                onScaleUpdate: (details) {
                  if (details.scale != 1 && details.pointerCount != 1) {
                    _view.camera.zoom(details.scale / _pinch);
                    _pinch = details.scale;
                  }
                  _view.camera.drag(
                    details.focalPointDelta.dx,
                    details.focalPointDelta.dy,
                  );
                  _touch();
                },
                onScaleEnd: (details) {
                  _view.camera.spin =
                      (-details.velocity.pixelsPerSecond.dx * 0.004).clamp(
                        -8.0,
                        8.0,
                      );
                  _touch();
                },
                onTapUp: (details) => _tap(details.localPosition),
                child: MouseRegion(
                  cursor: _view.hovered == null
                      ? SystemMouseCursors.grab
                      : SystemMouseCursors.click,
                  onHover: (event) => _hover(event.localPosition),
                  onExit: (_) => _hover(null),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: GalaxySky(
                            _view,
                            palette,
                            _backdrop,
                            _stars,
                            _wake,
                          ),
                        ),
                      ),
                      GalaxyFlows(
                        routes: widget.routes,
                        hubs: widget.hubs,
                        showUpstream: widget.showUpstream,
                        view: _view,
                      ),
                      RepaintBoundary(
                        key: const Key('galaxy-foreground'),
                        child: CustomPaint(
                          key: const Key('galaxy-canvas'),
                          size: Size.infinite,
                          painter: GalaxyPainter(
                            showUpstream: widget.showUpstream,
                            view: _view,
                            palette: palette,
                            text: widget.text,
                            labels: _labels,
                            hubs: widget.hubs,
                            planets: _planets,
                            geometry: _geometry,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
