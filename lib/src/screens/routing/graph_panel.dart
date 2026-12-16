import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/adaptive_access.dart';
import '../../models/route_graph.dart';
import '../../models/route_traffic.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import 'access_panel.dart';
import 'automatic_routes.dart';
import 'common.dart';
import 'graph_actions.dart';
import 'graph_editor.dart';
import 'route_details.dart';

class GraphPanel extends StatelessWidget {
  const GraphPanel({
    super.key,
    required this.state,
    required this.selected,
    required this.onSelected,
  });
  final ProxyState state;
  final String? selected;
  final ValueChanged<String> onSelected;

  Future<void> _edit(BuildContext context, [RouteGraph? graph]) async {
    final id = await showGraphEditor(context, state, graph: graph);
    if (context.mounted && id != null) onSelected(id);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final store = state.websiteRules;
    final defaultGraph = store.graph(store.defaultId);
    final graph =
        store.graph(selected) ?? defaultGraph ?? store.graphs.firstOrNull;
    final access = state.access.snapshot;
    final grouped = graph == null ? null : access?.grouped(graph);
    final traffic = store.traffic.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(
          s.routeGraphs,
          large: true,
          subtitle: store.graphsPaused
              ? s.routeSingleMode
              : defaultGraph == null
              ? s.routeNormal
              : s.routeCatchAll(defaultGraph.name),
          trailing: FilledButton.icon(
            onPressed: store.isBusy || store.graphs.length >= 64
                ? null
                : () => _edit(context),
            icon: const Icon(Icons.add, size: 18),
            label: Text(s.routeNew),
          ),
        ),
        const SizedBox(height: 16),
        if (store.graphsPaused)
          Align(alignment: Alignment.centerLeft, child: ResumeGraphs(store)),
        if (graph == null)
          RouteSurface(
            child: Row(
              children: [
                Icon(
                  Icons.account_tree_outlined,
                  color: theme.colorScheme.primary,
                  size: 28,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(s.routeEmpty, style: theme.textTheme.bodyMedium),
                ),
              ],
            ),
          )
        else ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final entry in store.graphs)
                ChoiceChip(
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (defaultGraph?.id == entry.id) ...[
                        const SizedBox(width: 8),
                        RouteTag(s.routeDefault, filled: true),
                      ],
                    ],
                  ),
                  selected: graph.id == entry.id,
                  onSelected: (_) => onSelected(entry.id),
                ),
            ],
          ),
          const SizedBox(height: 10),
          RouteSurface(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.account_tree_outlined,
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              grouped == null
                                  ? s.routeFallback
                                  : s.accessHeading,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          RouteTag(
                            store.status.active(graph.id)
                                ? s.routeActive
                                : s.routeIdle,
                          ),
                        ],
                      ),
                      TextButton.icon(
                        onPressed: store.isBusy
                            ? null
                            : () => _edit(context, graph),
                        icon: const Icon(Icons.edit_outlined, size: 17),
                        label: Text(s.routeEdit),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    grouped == null
                        ? s.routeFallbackHint(timeoutLabel(s, graph.timeoutMs))
                        : '${s.accessTiers} ${s.routeTimeout} · ${timeoutLabel(s, graph.timeoutMs)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (grouped != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: AutomaticRoutes(
                      state: state,
                      decision: grouped,
                      flows: traffic.available ? traffic.find(graph.id) : null,
                      enabled: !store.graphsPaused && access?.running == true,
                    ),
                  )
                else
                  _Chain(key: ValueKey(graph.id), graph: graph, state: state),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(
                        color: theme.colorScheme.outlineVariant,
                        height: 14,
                      ),
                      if (grouped == null)
                        _ExitSummary(state: state, graph: graph),
                      Wrap(
                        spacing: 8,
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          TextButton.icon(
                            icon: const Icon(Icons.insights_outlined, size: 18),
                            onPressed: () => showRouteDetails(
                              context,
                              state,
                              graphId: graph.id,
                            ),
                            label: Text(s.routeDetails),
                          ),
                          TextButton.icon(
                            icon: Icon(
                              graph == defaultGraph
                                  ? Icons.star
                                  : Icons.star_outline,
                              size: 18,
                            ),
                            label: Text(
                              graph == defaultGraph
                                  ? s.routeClearDefault
                                  : s.routeMakeDefault,
                            ),
                            onPressed: store.isBusy
                                ? null
                                : () => reportChange(
                                    context,
                                    store.setDefault(
                                      graph == defaultGraph ? null : graph.id,
                                    ),
                                  ),
                          ),
                          FilledButton.tonalIcon(
                            icon: const Icon(Icons.radar, size: 18),
                            label: Text(s.routeProbe),
                            onPressed: store.status.running && !store.isBusy
                                ? () => reportChange(
                                    context,
                                    store.probe(graphId: graph.id),
                                    success: s.routeProbeSent,
                                  )
                                : null,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Chain extends StatefulWidget {
  const _Chain({super.key, required this.graph, required this.state});
  final RouteGraph graph;
  final ProxyState state;
  @override
  State<_Chain> createState() => _ChainState();
}

class _ChainState extends State<_Chain> {
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final graph = widget.graph;
    final status = widget.state.websiteRules.status;
    final access = widget.state.access.snapshot;
    final decision = access?.selection(graph.id);
    // Graphs can render before the first access read or without a policy.
    // Keep the nullable decision out of the AOT-compiled card loop.
    final matches = decision != null && decision.matches(graph);
    final paths = matches ? decision.candidates : const <AccessPath>[];
    final skipChain =
        decision != null &&
        access?.settings(graph.id) != null &&
        (!decision.bound || !matches);
    final skips = access?.skipsIsolated(graph.id) == true;
    final next = widget.state.websiteRules.graphsPaused
        ? -1
        : widget.state.access.next(graph, status);
    final traffic = widget.state.websiteRules.traffic.value;
    final flows = traffic.available ? traffic.find(graph.id) : null;
    return CustomPaint(
      painter: _Grid(scheme.outlineVariant.withValues(alpha: 0.55)),
      child: LayoutBuilder(
        builder: (context, box) {
          final vertical =
              box.maxWidth < 570 ||
              MediaQuery.textScalerOf(context).scale(14) > 18;
          const connector = 46.0;
          final width = math.max(
            194.0,
            (box.maxWidth - 32 - connector * (graph.chain.length - 1)) /
                graph.chain.length,
          );
          final cards = [
            for (final (i, node) in graph.chain.indexed) ...[
              if (i > 0)
                SizedBox(
                  width: vertical ? null : connector,
                  height: vertical ? 28 : null,
                  child: RotatedBox(
                    quarterTurns: vertical ? 1 : 0,
                    child: CustomPaint(
                      size: const Size(double.infinity, 24),
                      painter: _Connection(
                        i == next ? scheme.primary : scheme.outlineVariant,
                        i == next,
                      ),
                    ),
                  ),
                ),
              SizedBox(
                width: vertical ? double.infinity : width,
                child: _Hop(
                  state: widget.state,
                  node: node,
                  rank: i,
                  chosen: i == next,
                  health: status.health(node),
                  access: paths.elementAtOrNull(i),
                  skipsIsolated: skips,
                  skipChain: skipChain,
                  counts: flows?.at(node),
                ),
              ),
            ],
          ];
          const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 18);
          if (vertical) {
            return Padding(
              padding: padding,
              child: Column(children: cards),
            );
          }
          return Scrollbar(
            controller: _scroll,
            thumbVisibility:
                graph.chain.length * width +
                    32 +
                    connector * (graph.chain.length - 1) >
                box.maxWidth + 1,
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: padding,
              child: Row(children: cards),
            ),
          );
        },
      ),
    );
  }
}

class _Grid extends CustomPainter {
  const _Grid(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (double y = 10; y < size.height; y += 18) {
      for (double x = 9; x < size.width; x += 18) {
        canvas.drawCircle(Offset(x, y), 0.65, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Grid oldDelegate) => oldDelegate.color != color;
}

class _Connection extends CustomPainter {
  const _Connection(this.color, this.active);
  final Color color;
  final bool active;
  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final right = Offset(size.width - 1, y);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(0, y), right, paint);
    canvas.drawLine(right - const Offset(6, 6), right, paint);
    canvas.drawLine(right - const Offset(6, -6), right, paint);
    if (active) {
      final center = Offset(size.width / 2, y);
      canvas.drawCircle(
        center,
        8,
        paint..color = color.withValues(alpha: 0.14),
      );
      canvas.drawCircle(center, 4, paint..color = color);
    }
  }

  @override
  bool shouldRepaint(_Connection oldDelegate) =>
      oldDelegate.color != color || oldDelegate.active != active;
}

class _Hop extends StatelessWidget {
  const _Hop({
    required this.state,
    required this.node,
    required this.rank,
    required this.chosen,
    required this.health,
    required this.access,
    required this.skipChain,
    required this.skipsIsolated,
    required this.counts,
  });
  final ProxyState state;
  final NodeTarget node;
  final int rank;
  final bool chosen;
  final RouteHealth? health;
  final AccessPath? access;
  final bool skipChain, skipsIsolated;
  final RouteCounts? counts;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = context.l10n;
    final down =
        skipChain ||
        (skipsIsolated && access?.quality == ForwardingQuality.isolated) ||
        health?.state == Reachability.unreachable ||
        access?.identityFailure == true ||
        access?.reachable == false;
    final latency = health?.latencyMs;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: scheme.surfaceContainerLowest,
        border: Border.all(
          color: chosen ? scheme.primary : scheme.outlineVariant,
          width: chosen ? 2 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withValues(alpha: 0.05),
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    rank == 0 ? s.routePrimary : s.routeBackup(rank),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: chosen ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                RouteTag(
                  node.endpoint.transport.label,
                  accent: node.endpoint.isQuic,
                ),
              ],
            ),
            const SizedBox(height: 12),
            HopLabel(node, state, pinned: true),
            if (counts case final volume?) ...[
              const SizedBox(height: 5),
              Text(
                s.routeStats(volume.routes, volume.open),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: volume.open > 0
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
            if (access case final path?) ...[
              const SizedBox(height: 8),
              Text(
                [
                  path.identityFailure
                      ? s.accessAuth
                      : '${s.accessTraffic} · ${qualityLabel(s, path.quality, skipsIsolated)}',
                  ?path.wire,
                  if (path.failures > 0) '${s.accessTimeouts} ${path.failures}',
                  if (path.retry case final wait?)
                    s.routeSeconds((wait / 1000).ceil()),
                ].join(' · '),
                style: theme.textTheme.labelMedium?.copyWith(
                  color:
                      path.quality == ForwardingQuality.isolated ||
                          path.identityFailure
                      ? scheme.error
                      : scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: HealthLabel(
                    health,
                    label:
                        health?.state == Reachability.reachable &&
                            health?.probing == false
                        ? down
                              ? s.accessCheck
                              : (chosen ? s.routeNext : s.routeStandby)
                        : null,
                  ),
                ),
                if (down)
                  Text(s.routeSkipped, style: theme.textTheme.labelSmall)
                else if (latency != null &&
                    health?.state == Reachability.reachable)
                  Text(
                    s.routeMillis(latency),
                    style: theme.textTheme.labelSmall,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ExitSummary extends StatelessWidget {
  const _ExitSummary({required this.state, required this.graph});
  final ProxyState state;
  final RouteGraph graph;
  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final view = state.access.snapshot;
    final decision = view?.selection(graph.id);
    final next = state.access.next(graph, state.websiteRules.status);
    final message = state.websiteRules.graphsPaused
        ? s.accessPaused
        : next == null
        ? s.accessStatusUnknown
        : decision != null &&
              view?.settings(graph.id) != null &&
              (!decision.bound || !decision.matches(graph))
        ? s.accessUnbound
        : next < 0
        ? s.routeExhausted
        : next == 0 || decision != null
        ? s.routeReady(graph.chain[next].displayName)
        : s.routeSkippedCount(next, graph.chain[next].displayName);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            next == null
                ? Icons.help_outline
                : next < 0
                ? Icons.cloud_off
                : next == 0
                ? Icons.route_outlined
                : Icons.hub_outlined,
            size: 18,
            color: next == null
                ? scheme.onSurfaceVariant
                : next == 0
                ? scheme.primary
                : scheme.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: next != null && next < 0
                    ? scheme.error
                    : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
