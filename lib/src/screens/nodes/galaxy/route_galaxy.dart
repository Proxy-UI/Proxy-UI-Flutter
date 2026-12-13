import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../../models/route_traffic.dart';
import '../../../models/website_rule.dart';
import '../../../providers/proxy_provider.dart';
import '../../../widgets/node_badges.dart';
import '../../../widgets/planet_glyph.dart';
import '../../routing/graph_actions.dart';
import '../../routing/pin_info.dart';
import '../../routing/route_details.dart';
import 'flow_motion.dart';
import 'galaxy_model.dart';
import 'route_links.dart';

typedef _Branch = ({GraphTraffic graph, List<NodeTarget> pins});

/// Keep graph priority stable as weights change. Bound the visible labels and
/// links even if all 64 graphs and 512 pins have traffic simultaneously.
List<List<_Branch>> _pages(List<GraphTraffic> graphs, int capacity) {
  final pages = <List<_Branch>>[];
  var left = 0;
  for (final graph in graphs) {
    final pins = graph.hasTraffic
        ? graph.graph.chain.where((p) => graph.at(p) != noRoutes).toList()
        : graph.graph.chain;
    for (var start = 0; start < pins.length;) {
      final length = math.min(capacity, pins.length - start);
      if (left < length) {
        pages.add([]);
        left = capacity;
      }
      pages.last.add((graph: graph, pins: pins.sublist(start, start + length)));
      left -= length;
      start += length;
    }
  }
  return pages;
}

/// Keep the labelled orbs still while open and newly selected streams flow.
class RouteGalaxy extends StatefulWidget {
  const RouteGalaxy({
    super.key,
    required this.state,
    required this.traffic,
    required this.navigation,
    required this.onSelect,
    this.inset = EdgeInsets.zero,
  });

  final ProxyState state;
  final RouteTraffic traffic;
  final Widget navigation;
  final ValueChanged<GalaxyLocation> onSelect;
  final EdgeInsets inset;

  @override
  State<RouteGalaxy> createState() => _RouteGalaxyState();
}

class _RouteGalaxyState extends State<RouteGalaxy> {
  String? _selected;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final traffic = widget.traffic;
    final s = context.l10n;
    final theme = Theme.of(context);
    final graphs = [
      ?traffic.primary,
      for (final entry in traffic.graphs)
        if (!entry.isDefault && entry.hasTraffic) entry,
      for (final entry in traffic.graphs)
        if (!entry.isDefault && entry.assigned && !entry.hasTraffic) entry,
    ];
    if (graphs.isEmpty) return const SizedBox.shrink();
    final selected = graphs.where((g) => g.graph.id == _selected).firstOrNull;
    final total = selected?.total ?? traffic.total;
    final stats = trafficLabel(s, traffic, total);
    final height = MediaQuery.textScalerOf(context).scale(14);
    return ClipRect(
      key: const Key('route-galaxy'),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const RouteSky(),
          Padding(
            padding: widget.inset + const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: PopupMenuButton<String>(
                          key: const Key('filter-routes'),
                          enabled: graphs.length > 1,
                          tooltip: s.routeChooseGraph,
                          onSelected: (id) => setState(() {
                            _selected = id.isEmpty ? null : id;
                            _page = 0;
                          }),
                          itemBuilder: (_) => [
                            CheckedPopupMenuItem(
                              value: '',
                              checked: selected == null,
                              child: Text(s.routeMapAll),
                            ),
                            for (final g in graphs)
                              CheckedPopupMenuItem(
                                value: g.graph.id,
                                checked: selected == g,
                                child: Text(
                                  g.graph.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 12,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.account_tree_outlined,
                                  color: theme.colorScheme.primary,
                                  size: 19,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    selected?.graph.name ?? s.routeLiveMap,
                                    style: theme.textTheme.titleSmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (graphs.length > 1)
                                  const Icon(Icons.expand_more, size: 18),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    widget.navigation,
                  ],
                ),
                if (traffic.paused)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.routeSingleMode,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ResumeGraphs(widget.state.websiteRules),
                    ],
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final row = 86 + 3.8 * height;
                      final capacity = ((box.maxHeight - 52) / row)
                          .floor()
                          .clamp(1, 7);
                      final pages = _pages(
                        selected == null ? graphs : [selected],
                        capacity,
                      );
                      final index = _page.clamp(0, pages.length - 1);
                      return Column(
                        children: [
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, area) {
                                final minHeight = row + 16;
                                final size = Size(
                                  area.maxWidth,
                                  math.max(minHeight, area.maxHeight),
                                );
                                final map = _FlowMap(
                                  state: widget.state,
                                  size: size,
                                  branches: pages[index],
                                  onSelect: widget.onSelect,
                                );
                                return area.maxHeight < minHeight
                                    ? SingleChildScrollView(
                                        child: SizedBox.fromSize(
                                          size: size,
                                          child: map,
                                        ),
                                      )
                                    : map;
                              },
                            ),
                          ),
                          Row(
                            children: [
                              IconButton(
                                tooltip: s.routeStatsHint,
                                icon: const Icon(Icons.info_outline, size: 19),
                                onPressed: () => showDialog<void>(
                                  context: context,
                                  builder: (dialog) => AlertDialog(
                                    title: Text(s.routeLiveMap),
                                    content: Text(s.routeStatsHint),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(dialog),
                                        child: Text(s.close),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  stats,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (pages.length > 1) ...[
                                IconButton(
                                  tooltip: s.routeMapPrevious,
                                  onPressed: index == 0
                                      ? null
                                      : () => setState(() => _page = index - 1),
                                  icon: const Icon(Icons.chevron_left),
                                ),
                                Text(
                                  '${index + 1} / ${pages.length}',
                                  style: theme.textTheme.labelMedium,
                                ),
                                IconButton(
                                  tooltip: s.routeMapNext,
                                  onPressed: index + 1 == pages.length
                                      ? null
                                      : () => setState(() => _page = index + 1),
                                  icon: const Icon(Icons.chevron_right),
                                ),
                              ],
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FlowMap extends StatelessWidget {
  const _FlowMap({
    required this.state,
    required this.size,
    required this.branches,
    required this.onSelect,
  });
  final ProxyState state;
  final Size size;
  final List<_Branch> branches;
  final ValueChanged<GalaxyLocation> onSelect;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final compact = size.width < 510;
    String volumeLabel(RouteCounts counts) => compact
        ? s.routeCompactStats(counts.routes, counts.open)
        : s.routeCounts(counts.routes, counts.open);
    final rows = branches.fold(0, (n, branch) => n + branch.pins.length);
    final rowHeight = math.min(size.height / rows, 210.0);
    final firstY = (size.height - rowHeight * rows) / 2 + rowHeight / 2 - 22;
    final home = Offset(size.width * .105, size.height / 2 - 22);
    final maxRoutes = branches.fold(
      1,
      (n, b) => math.max(n, b.graph.total.routes),
    );
    final still = MediaQuery.disableAnimationsOf(context);
    final links = <RouteLink>[];
    final bodies = <Widget>[];
    void body({
      required String key,
      required Offset center,
      required double width,
      required Widget glyph,
      required String title,
      required VoidCallback onTap,
      String? secondary,
      String? caption,
      String? tooltip,
      Color? accent,
    }) {
      bodies.add(
        Positioned(
          left: center.dx - width / 2,
          top: center.dy - 36,
          width: width,
          child: _Body(
            key: ValueKey(key),
            glyph: glyph,
            title: title,
            onTap: onTap,
            secondary: secondary,
            caption: caption,
            tooltip: tooltip,
            accent: accent,
          ),
        ),
      );
    }

    body(
      key: 'route-home',
      center: home,
      width: size.width * .21,
      title: s.galaxyHome,
      onTap: () => onSelect(const GalaxyLocation(homeId)),
      glyph: PlanetGlyph(
        color: scheme.primary,
        size: compact ? 46 : 62,
        ring: true,
      ),
    );
    var row = 0;
    for (final branch in branches) {
      final g = branch.graph;
      final graph = g.graph;
      final color = routeColor(scheme, g.index);
      final hub = Offset(
        size.width * .409,
        firstY + rowHeight * (row + (branch.pins.length - 1) / 2),
      );
      final weight = math.sqrt(g.total.routes / maxRoutes);
      links.add((
        from: home,
        to: hub,
        color: color,
        weight: weight,
        active: g.total.open > 0,
        flowing: g.hasFlow,
        guide: !g.hasTraffic,
      ));
      void details() => showRouteDetails(context, state, graphId: graph.id);
      body(
        key: 'route-hub-${graph.id}',
        center: hub,
        width: size.width * .365,
        title: graph.name,
        secondary: g.isDefault
            ? s.routeDefault
            : s.routeSiteCount(g.sites.length),
        caption: g.hasTraffic ? volumeLabel(g.total) : null,
        accent: color,
        onTap: details,
        glyph: _Orb(
          color: color,
          size: (compact ? 32 : 38) + weight * (compact ? 12 : 18),
          active: g.total.open > 0,
        ),
      );
      for (final pin in branch.pins) {
        final rank = graph.chain.indexOf(pin);
        final node = pinNode(state, pin);
        final code = pinCountry(state, node, pin);
        final place = pinPlace(context, code);
        final volume = g.at(pin);
        final target = Offset(size.width * .799, firstY + row++ * rowHeight);
        final pinWeight = math.sqrt(volume.routes / maxRoutes);
        final guide = volume == noRoutes;
        final label = guide
            ? (rank == 0 ? s.routePrimary : s.routeBackup(rank))
            : volumeLabel(volume);
        final endpoint =
            '${pin.endpoint.address} · ${pin.endpoint.transport.label}';
        links.add((
          from: hub,
          to: target,
          color: color,
          weight: pinWeight,
          active: volume.open > 0,
          flowing: g.flowing(pin),
          guide: guide,
        ));
        body(
          key: 'route-pin-${graph.id}-$rank',
          center: target,
          width: size.width * .398,
          title: place,
          secondary: compact ? pin.endpoint.host : endpoint,
          caption: label,
          tooltip: '${graph.name} → $place\n${pin.nodeId}\n$endpoint\n$label',
          accent: guide ? scheme.onSurfaceVariant : color,
          onTap: node == null
              ? details
              : () => onSelect(
                  GalaxyLocation(node.storageKey, graphId: graph.id, pin: pin),
                ),
          glyph: _Orb(
            color: color,
            size: (compact ? 27 : 31) + pinWeight * (compact ? 20 : 27),
            active: volume.open > 0,
            country: code,
          ),
        );
      }
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: RouteLinks(
                links,
                home,
                scheme.primary,
                dark,
                still: still,
              ),
            ),
          ),
        ),
        if (!still && links.any((l) => l.flowing))
          Positioned.fill(
            child: FlowMotion(
              painter: (phase) => RouteTrails(links, dark, phase),
            ),
          ),
        ...bodies,
      ],
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required super.key,
    required this.glyph,
    required this.title,
    required this.onTap,
    this.secondary,
    this.caption,
    this.tooltip,
    this.accent,
  });

  final Widget glyph;
  final String title;
  final String? secondary;
  final String? caption;
  final String? tooltip;
  final Color? accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget label(String value, TextStyle? style) => Text(
      value,
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    return Tooltip(
      message: tooltip ?? title,
      excludeFromSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: 72, child: Center(child: glyph)),
              label(
                title,
                theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (secondary != null)
                label(
                  secondary!,
                  theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              if (caption != null)
                label(
                  caption!,
                  theme.textTheme.labelMedium?.copyWith(
                    color: accent,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Orb extends StatelessWidget {
  const _Orb({
    required this.color,
    required this.size,
    required this.active,
    this.country,
  });
  final Color color;
  final double size;
  final bool active;
  final String? country;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CustomPaint(
      painter: _Glow(color, active),
      child: Container(
        width: size + 9,
        height: size + 9,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: active ? Border.all(color: color, width: 1.65) : null,
        ),
        child: country != null
            ? CountryFlagBadge(code: country!, size: size)
            : Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    center: const Alignment(-.45, -.56),
                    radius: .95,
                    colors: [
                      Color.lerp(color, Colors.white, .32)!,
                      color,
                      Color.lerp(color, scheme.onSurface, .25)!,
                    ],
                  ),
                ),
                child: Icon(
                  Icons.account_tree_rounded,
                  color:
                      ThemeData.estimateBrightnessForColor(color) ==
                          Brightness.light
                      ? Colors.black87
                      : Colors.white,
                  size: size * .52,
                ),
              ),
      ),
    );
  }
}

/// A single radial fill instead of an offscreen blur for each live planet.
class _Glow extends CustomPainter {
  const _Glow(this.color, this.active);
  final Color color;
  final bool active;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide;
    final bounds = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: active ? .27 : .10),
            color.withValues(alpha: 0),
          ],
          stops: const [.42, 1],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_Glow old) => old.color != color || old.active != active;
}
