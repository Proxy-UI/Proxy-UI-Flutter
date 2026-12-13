import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../../models/route_traffic.dart';
import '../../../models/website_rule.dart';
import '../../../providers/proxy_provider.dart';
import '../../../widgets/node_badges.dart';
import '../../routing/graph_actions.dart';
import '../../routing/pin_info.dart';
import '../../routing/route_details.dart';
import '../../routing/traffic_builder.dart';
import 'galaxy_canvas.dart';
import 'galaxy_flows.dart';
import 'galaxy_model.dart';
import 'galaxy_painter.dart';
import 'route_links.dart';

/// The same routed scene is used on the dashboard and in the full catalogue.
/// Sampling never rebuilds the scene, changes the camera or resets selection.
class RoutedGalaxy extends StatefulWidget {
  const RoutedGalaxy({
    super.key,
    required this.state,
    required this.scene,
    required this.text,
    required this.onSelect,
    required this.inset,
    this.selected,
    this.controller,
    required this.onLocate,
    required this.graphId,
    required this.onGraph,
    this.showChain = true,
    this.compact = false,
  });

  final ProxyState state;
  final GalaxyScene scene;
  final GalaxyText text;
  final String? selected;
  final GalaxyController? controller;
  final ValueChanged<String?> onSelect;
  final ValueChanged<GalaxyLocation> onLocate;
  final String? graphId;
  final ValueChanged<String> onGraph;
  final EdgeInsets inset;
  final bool showChain;
  final bool compact;

  @override
  State<RoutedGalaxy> createState() => _RoutedGalaxyState();
}

typedef _Body = ({CountrySystem system, NodePlanet planet});

class _RoutedGalaxyState extends State<RoutedGalaxy> {
  Map<String, _Body>? _bodies;
  Map<String, _Body> get bodies => _bodies ??= {
    for (final system in widget.scene.systems)
      for (final planet in system.planets)
        planet.id: (system: system, planet: planet),
  };

  @override
  void didUpdateWidget(RoutedGalaxy old) {
    super.didUpdateWidget(old);
    if (old.scene != widget.scene) _bodies = null;
  }

  bool _matches(NodeTarget pin) =>
      pinNode(widget.state, pin)?.storageKey == widget.selected;

  GraphTraffic? _inspect(RouteTraffic traffic) {
    final chosen = traffic.find(widget.graphId);
    if (chosen != null) return chosen;
    if (widget.selected != null) {
      final containing =
          traffic.leadingExit(accepts: _matches)?.graph ??
          traffic.graphs.where((g) => g.graph.chain.any(_matches)).firstOrNull;
      if (containing != null) return containing;
    }
    return traffic.primary ??
        traffic.leadingExit()?.graph ??
        traffic.graphs.where((g) => g.assigned).firstOrNull ??
        traffic.graphs.firstOrNull;
  }

  /// Keep the inspected chain complete. Fill remaining lanes with the
  /// busiest other exits, bounded even for a 64 × 8 profile.
  ({List<GalaxyRoute> routes, int remaining}) _routes(
    RouteTraffic traffic,
    GraphTraffic focus,
    ColorScheme scheme,
  ) {
    final routes = <GalaxyRoute>[];
    final lanes = <String, int>{};
    final other = <RouteExit>[];
    final maxRoutes = traffic.graphs.fold(
      1,
      (n, g) => math.max(n, g.total.routes),
    );
    var remaining = 0;
    void add(GraphTraffic graph, NodeTarget pin) {
      final counts = graph.at(pin);
      final body = bodies[pinNode(widget.state, pin)?.storageKey];
      if (body == null || (counts == noRoutes && traffic.paused)) return;
      if (routes.length >= 24) {
        remaining++;
        return;
      }
      final lane = lanes.update(
        body.planet.id,
        (n) => n + 1,
        ifAbsent: () => 0,
      );
      routes.add((
        system: body.system,
        planet: body.planet,
        color: routeColor(scheme, graph.index),
        weight: math.sqrt(counts.routes / maxRoutes),
        lane: lane.isEven ? lane ~/ 2 : -((lane + 1) ~/ 2),
        guide: counts == noRoutes,
        active: counts.open > 0,
        flowing: graph.flowing(pin),
      ));
    }

    for (final pin in focus.graph.chain) {
      add(focus, pin);
    }
    for (final exit in traffic.exits) {
      if (exit.graph != focus) other.add(exit);
    }
    if (other.length + routes.length > 24) other.sort(compareExits);
    for (final exit in other) {
      add(exit.graph, exit.pin);
    }
    // Paint the inspected graph last when several paths overlap.
    return (
      routes: routes.reversed.toList(growable: false),
      remaining: remaining,
    );
  }

  @override
  Widget build(BuildContext context) => TrafficBuilder(
    store: widget.state.websiteRules,
    builder: (context, traffic) {
      final inspected = _inspect(traffic);
      final map = inspected == null
          ? null
          : _routes(traffic, inspected, Theme.of(context).colorScheme);
      final chain = widget.showChain && inspected != null;
      return Stack(
        fit: StackFit.expand,
        children: [
          GalaxyCanvas(
            scene: widget.scene,
            text: widget.text,
            selected: widget.selected,
            controller: widget.controller,
            onSelect: widget.onSelect,
            semanticLabel: context.l10n.galaxySemantics,
            inset:
                widget.inset +
                EdgeInsets.only(
                  bottom: !chain
                      ? 0
                      : widget.compact
                      ? 70
                      : 108,
                ),
            showUpstream: traffic.primary == null || traffic.paused,
            routes: map?.routes ?? const [],
          ),
          if (chain)
            Positioned(
              left: widget.inset.left + 14,
              right: widget.inset.right + (widget.controller == null ? 14 : 68),
              bottom: widget.inset.bottom + 14,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: _ChainBar(
                  state: widget.state,
                  traffic: traffic,
                  graph: inspected,
                  compact: widget.compact,
                  selected: bodies[widget.selected]?.planet.node,
                  remaining: map!.remaining,
                  onGraph: widget.onGraph,
                  onLocate: widget.onLocate,
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _ChainBar extends StatelessWidget {
  const _ChainBar({
    required this.state,
    required this.traffic,
    required this.graph,
    required this.selected,
    required this.remaining,
    required this.compact,
    required this.onGraph,
    required this.onLocate,
  });
  final ProxyState state;
  final RouteTraffic traffic;
  final GraphTraffic graph;
  final GalaxyNode? selected;
  final int remaining;
  final bool compact;
  final ValueChanged<String> onGraph;
  final ValueChanged<GalaxyLocation> onLocate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.l10n;
    final scheme = theme.colorScheme;
    final color = routeColor(scheme, graph.index);
    final chain = graph.graph.chain;
    void details() => showRouteDetails(context, state, graphId: graph.graph.id);
    final heading = Row(
      children: [
        Expanded(
          child: PopupMenuButton<String>(
            key: const Key('galaxy-choose-graph'),
            tooltip: s.routeChooseGraph,
            enabled: traffic.graphs.length > 1,
            onSelected: onGraph,
            itemBuilder: (context) => [
              for (final entry in traffic.graphs)
                CheckedPopupMenuItem(
                  checked: entry == graph,
                  value: entry.graph.id,
                  child: Text(
                    entry.isDefault
                        ? s.routeDefaultName(entry.graph.name)
                        : entry.graph.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            child: SizedBox(
              height: 44,
              child: Row(
                children: [
                  Icon(Icons.account_tree_outlined, size: 17, color: color),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      graph.graph.name,
                      style: theme.textTheme.titleSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (traffic.graphs.length > 1)
                    const Icon(Icons.expand_more, size: 18),
                ],
              ),
            ),
          ),
        ),
        if (traffic.paused)
          ResumeGraphs(
            state.websiteRules,
            compact: compact || MediaQuery.sizeOf(context).width < 500,
          )
        else if (remaining > 0)
          Tooltip(
            message: s.routeRemaining(remaining),
            child: Text('+$remaining'),
          )
        else if (!compact)
          Flexible(
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                graph.hasTraffic
                    ? s.routeCompactStats(graph.total.routes, graph.total.open)
                    : s.routeComponent,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        IconButton(
          key: const Key('galaxy-graph-details'),
          tooltip: s.routeDetails,
          onPressed: details,
          icon: const Icon(Icons.info_outline, size: 19),
        ),
      ],
    );
    final pins = SingleChildScrollView(
      key: ValueKey(graph.graph.id),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (rank, pin) in chain.indexed) ...[
            if (rank != 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Icon(
                  Icons.chevron_right,
                  size: 17,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            _pin(context, rank, pin, color, details),
          ],
        ],
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: (chain.length * 148.0 + 20).clamp(350.0, 620.0),
      ),
      child: Material(
        key: const Key('galaxy-chain'),
        color: scheme.surfaceContainerLow.withValues(alpha: .95),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .55)),
        ),
        clipBehavior: Clip.antiAlias,
        elevation: 3,
        shadowColor: Colors.black26,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, compact ? 4 : 0, 6, compact ? 4 : 8),
          child: compact
              ? Row(
                  children: [
                    SizedBox(width: traffic.paused ? 225 : 185, child: heading),
                    Expanded(child: pins),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [heading, pins],
                ),
        ),
      ),
    );
  }

  Widget _pin(
    BuildContext context,
    int rank,
    NodeTarget pin,
    Color color,
    VoidCallback details,
  ) {
    final node = pinNode(state, pin);
    final code = pinCountry(state, node, pin);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = context.l10n;
    final counts = graph.at(pin);
    final live = counts.open > 0;
    final chosen =
        node != null &&
        selected?.id == node.storageKey &&
        selected?.carrier == pin.endpoint.transport;
    final description = node == null ? s.routePinMissing : s.routeLocate;
    final status = trafficLabel(s, traffic, counts);
    return Tooltip(
      message:
          '${pinPlace(context, code)} · ${pin.endpoint.label}\n$status\n$description',
      child: Material(
        color: chosen
            ? scheme.primaryContainer
            : live
            ? color.withValues(alpha: .13)
            : scheme.surfaceContainerHigh,
        shape: StadiumBorder(
          side: BorderSide(
            color: live
                ? color
                : chosen
                ? scheme.primary
                : scheme.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('galaxy-pin-${graph.graph.id}-$rank'),
          onTap: node == null
              ? details
              : () => onLocate(
                  GalaxyLocation(
                    node.storageKey,
                    graphId: graph.graph.id,
                    pin: pin,
                  ),
                ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${rank + 1}',
                  style: theme.textTheme.labelMedium?.copyWith(color: color),
                ),
                const SizedBox(width: 6),
                CountryFlagBadge(code: code, size: 20),
                const SizedBox(width: 6),
                Text(
                  code.isEmpty ? '—' : code,
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(width: 5),
                Text(
                  pin.endpoint.transport.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (live) ...[
                  const SizedBox(width: 6),
                  Icon(Icons.circle, color: color, size: 7),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
