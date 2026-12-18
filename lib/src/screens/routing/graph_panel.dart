import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/adaptive_access.dart';
import '../../models/graph_draft.dart';
import '../../models/route_graph.dart';
import '../../models/route_traffic.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import 'route_status.dart';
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
    final warning = graph == null
        ? null
        : accessWarning(s, state.access, graph);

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
        if (defaultGraph == null || store.graphsPaused)
          RouteRepair(state: state),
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
                              s.routeOrder,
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
                    warning ??
                        s.routeFallbackHint(timeoutLabel(s, graph.timeoutMs)),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: warning == null
                          ? theme.colorScheme.onSurfaceVariant
                          : theme.colorScheme.error,
                    ),
                  ),
                ),
                if (warning == null) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: RouteRepair(state: state, graph: graph),
                  ),
                  _Chain(key: ValueKey(graph.id), graph: graph, state: state),
                ],
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(
                        color: theme.colorScheme.outlineVariant,
                        height: 14,
                      ),
                      if (warning == null)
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
    final matches =
        decision != null && decision.bound && decision.matches(graph);
    final paths = matches ? decision.candidates : const <AccessPath>[];
    final tiers = access?.decision(graph)?.tiers;
    final rows = tiers == null
        ? [
            for (final node in graph.chain) [node],
          ]
        : [
            for (final tier in tiers) [for (final path in tier) path.pin],
          ];
    final enabled =
        !widget.state.websiteRules.graphsPaused &&
        status.running &&
        (access?.settings(graph.id) == null || access?.running == true);
    final next = enabled ? widget.state.access.next(graph, status) : null;
    final chosen = next == null || next < 0
        ? null
        : graph.chain.elementAtOrNull(next);
    final traffic = widget.state.websiteRules.traffic.value;
    final flows = traffic.available ? traffic.find(graph.id) : null;
    final selected = rows.indexWhere(
      (row) => row.any((pin) => pin.key == chosen?.key),
    );
    final byPin = {for (final path in paths) path.pin.key: path};
    return CustomPaint(
      painter: _Grid(scheme.outlineVariant.withValues(alpha: 0.55)),
      child: LayoutBuilder(
        builder: (context, box) {
          final vertical =
              box.maxWidth < 570 ||
              MediaQuery.textScalerOf(context).scale(14) > 18;
          const connector = 46.0;
          final width = math.max(
            230.0,
            (box.maxWidth - 32 - connector * (rows.length - 1)) / rows.length,
          );
          final cards = [
            for (final (i, row) in rows.indexed) ...[
              if (i > 0)
                SizedBox(
                  width: vertical ? null : connector,
                  height: vertical ? 22 : null,
                  child: RotatedBox(
                    quarterTurns: vertical ? 1 : 0,
                    child: CustomPaint(
                      size: const Size(double.infinity, 24),
                      painter: _Connection(
                        i == selected ? scheme.primary : scheme.outlineVariant,
                        i == selected,
                      ),
                    ),
                  ),
                ),
              SizedBox(
                width: vertical ? double.infinity : width,
                child: _RankCard(
                  state: widget.state,
                  pins: row,
                  rank: i,
                  chosen: i == selected ? chosen : null,
                  paths: byPin,
                  flows: flows,
                  skips: access?.skipsIsolated(graph.id) == true,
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
                rows.length * width + 32 + connector * (rows.length - 1) >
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

class _RankCard extends StatelessWidget {
  const _RankCard({
    required this.state,
    required this.pins,
    required this.rank,
    required this.chosen,
    required this.paths,
    required this.flows,
    required this.skips,
  });

  final ProxyState state;
  final List<NodeTarget> pins;
  final int rank;
  final NodeTarget? chosen;
  final Map<RouteKey, AccessPath> paths;
  final GraphTraffic? flows;
  final bool skips;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = context.l10n;
    final volume = flows == null
        ? null
        : pins.fold(noRoutes, (total, pin) => total + flows!.at(pin));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: scheme.surfaceContainerLowest,
        border: Border.all(
          color: chosen == null ? scheme.outlineVariant : scheme.primary,
          width: chosen == null ? 1 : 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  rank == 0 ? s.routePrimary : s.routeBackup(rank),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: chosen == null
                        ? scheme.onSurfaceVariant
                        : scheme.primary,
                  ),
                ),
                if (volume != null && volume != noRoutes)
                  Text(
                    s.routeStats(volume.routes, volume.open),
                    style: theme.textTheme.labelSmall,
                  ),
              ],
            ),
            for (final group in nodeRuns(pins)) ...[
              const SizedBox(height: 7),
              HopLabel(group.first, state, pinned: group.length == 1),
              for (final pin in group) ...[
                const SizedBox(height: 5),
                _Protocol(
                  pin: pin,
                  chosen: chosen?.key == pin.key,
                  health: state.websiteRules.status.health(pin),
                  path: paths[pin.key],
                  skips: skips,
                  flows: flows,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _Protocol extends StatelessWidget {
  const _Protocol({
    required this.pin,
    required this.chosen,
    required this.health,
    required this.path,
    required this.skips,
    required this.flows,
  });
  final NodeTarget pin;
  final bool chosen, skips;
  final RouteHealth? health;
  final AccessPath? path;
  final GraphTraffic? flows;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final value = path;
    final reason = value == null
        ? null
        : blockedLabel(s, value, skipIsolated: skips);
    final failed = reason != null || health?.state == Reachability.unreachable;
    final opened = flows?.at(pin).open ?? 0;
    final wires = flows?.activeWires(pin) ?? '';
    final quality = value?.quality ?? ForwardingQuality.unknown;
    final color = failed
        ? scheme.error
        : chosen
        ? scheme.primary
        : scheme.onSurfaceVariant;
    return Wrap(
      key: ValueKey(pin.key),
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          accessEndpoint(pin),
          style: theme.textTheme.labelLarge?.copyWith(color: color),
        ),
        if (opened > 0)
          RouteTag(
            '${s.routeInUseNow} · ${wires.isEmpty ? opened : wires}',
            filled: true,
          )
        else if (!failed && value?.forwardingCheck != null)
          Text(v3Label(s, value!), style: theme.textTheme.labelMedium)
        else if (chosen && value?.verified == true)
          Text(value!.wire!, style: theme.textTheme.labelMedium),
        if (!failed && value?.v3Supported == false)
          Text(s.routeV3Unsupported, style: theme.textTheme.labelSmall),
        if (failed)
          Text(
            reason ?? s.healthUnreachable,
            style: theme.textTheme.labelMedium?.copyWith(color: scheme.error),
          )
        else if (quality != ForwardingQuality.healthy &&
            quality != ForwardingQuality.unknown)
          Text(
            qualityLabel(s, quality, skips),
            style: theme.textTheme.labelMedium,
          )
        else if (value?.p90 case final latency?)
          Text(
            '${s.routeResponse} ${s.routeMillis(latency)}',
            style: theme.textTheme.labelSmall,
          )
        else if (health?.latencyMs case final latency?
            when health?.state == Reachability.reachable)
          Text(
            '${s.accessCheck} ${s.routeMillis(latency)}',
            style: theme.textTheme.labelSmall,
          ),
        if (failed)
          RouteTag(s.routeSkipped)
        else if (chosen)
          Icon(
            Icons.check_circle,
            size: 16,
            color: scheme.primary,
            semanticLabel: s.routeNext,
          ),
      ],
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
    final theme = Theme.of(context);
    final store = state.websiteRules;
    final view = state.access.snapshot;
    final decision = view?.decision(graph);
    final next = state.access.next(graph, store.status);
    final pin = next == null || next < 0
        ? null
        : graph.chain.elementAtOrNull(next);
    final online =
        store.status.running && (decision == null || view?.running == true);
    final message = store.graphsPaused
        ? s.accessPaused
        : !online
        ? s.routeOffline
        : next == null
        ? s.accessStatusUnknown
        : pin == null
        ? s.routeExhausted
        : '${s.routeNext} · ${accessEndpoint(pin)}';
    final error = online && !store.graphsPaused && pin == null;
    final color = error ? theme.colorScheme.error : theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(
            error ? Icons.cloud_off_outlined : Icons.route_outlined,
            size: 18,
            color: color,
          ),
          Text(
            message,
            style: theme.textTheme.labelLarge?.copyWith(color: color),
          ),
          if (online &&
              !store.graphsPaused &&
              pin != null &&
              decision != null &&
              decision.reason != 'saved_order')
            Text(
              accessReason(s, decision.reason),
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}
