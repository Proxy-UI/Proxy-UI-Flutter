import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/node_model.dart';
import '../../models/route_traffic.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../widgets/node_badges.dart';
import 'automatic_routes.dart';
import 'common.dart';
import 'graph_actions.dart';
import 'graph_editor.dart';
import 'pin_info.dart';
import 'route_status.dart';
import 'traffic_builder.dart';

Future<void> showRouteDetails(
  BuildContext context,
  ProxyState state, {
  String? graphId,
}) => showDialog<void>(
  context: context,
  builder: (_) => _RouteDetails(state: state, graphId: graphId),
);

/// The ordinary upstream and the route policy can be edited independently.
/// Opening the policy above the settings form keeps the user's draft intact.
class RouteSummary extends StatelessWidget {
  const RouteSummary(this.state, {super.key, this.settings = false, this.node});

  final ProxyState state;
  final bool settings;
  final NodeInfo? node;

  @override
  Widget build(BuildContext context) => TrafficBuilder(
    store: state.websiteRules,
    builder: (context, traffic) {
      final s = context.l10n;
      final theme = Theme.of(context);
      if (node case final item?) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final graph in traffic.graphs)
              for (final (rank, pin) in graph.graph.chain.indexed)
                if (matchesPin(state, item, pin))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 15,
                      child: Text(
                        '${rank + 1}',
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    title: Text(
                      '${graph.graph.name} · ${pin.endpoint.transport.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(trafficLabel(s, traffic, graph.at(pin))),
                    trailing: const Icon(Icons.info_outline, size: 18),
                    onTap: () => showRouteDetails(
                      context,
                      state,
                      graphId: graph.graph.id,
                    ),
                  ),
          ],
        );
      }
      if (traffic.graphs.isEmpty) return const SizedBox.shrink();
      final primary = traffic.primary;
      final selected =
          primary ?? traffic.graphs.where((g) => g.hasTraffic).firstOrNull;
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Material(
          color: theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('route-summary'),
            onTap: () =>
                showRouteDetails(context, state, graphId: selected?.graph.id),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.account_tree_outlined,
                        color: theme.colorScheme.primary,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          traffic.paused
                              ? s.routeSingleMode
                              : primary == null
                              ? s.routeGraphs
                              : s.routeDefaultName(primary.graph.name),
                          style: theme.textTheme.titleSmall,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(Icons.info_outline, size: 18),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (traffic.paused)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ResumeGraphs(state.websiteRules),
                    ),
                  if (primary != null && !traffic.paused) ...[
                    _ChainPreview(state, primary),
                    const SizedBox(height: 8),
                  ],
                  Text(
                    '${s.routeMapAll} · ${trafficLabel(s, traffic, traffic.total)}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  if (settings) ...[
                    const SizedBox(height: 4),
                    Text(
                      s.routeConfigHint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _ChainPreview extends StatelessWidget {
  const _ChainPreview(this.state, this.entry);
  final ProxyState state;
  final GraphTraffic entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final decision = state.access.snapshot?.decision(entry.graph);
    final chain = decision == null
        ? entry.graph.chain
        : [
            for (final tier in decision.tiers)
              tier.where((p) => p == decision.choice).firstOrNull?.pin ??
                  tier.first.pin,
          ];
    final shown = chain.take(3);
    final children = <Widget>[];
    for (final (index, pin) in shown.indexed) {
      final code = pinCountry(state, pinNode(state, pin), pin);
      children.add(
        Tooltip(
          message: pin.endpoint.label,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${index + 1}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 5),
              CountryFlagBadge(code: code, size: 20),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  code.isEmpty ? pin.displayName : pinPlace(context, code),
                  style: theme.textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    }
    final remaining = chain.length - shown.length;
    if (remaining > 0) {
      children.add(Text('+$remaining', style: theme.textTheme.labelSmall));
    }
    return Wrap(
      spacing: 14,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
  }
}

class _RouteDetails extends StatefulWidget {
  const _RouteDetails({required this.state, this.graphId});
  final ProxyState state;
  final String? graphId;

  @override
  State<_RouteDetails> createState() => _RouteDetailsState();
}

class _RouteDetailsState extends State<_RouteDetails> {
  late String? _id = widget.graphId;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final store = widget.state.websiteRules;
    return TrafficBuilder(
      store: store,
      builder: (context, traffic) {
        final selected =
            traffic.find(_id) ?? traffic.primary ?? traffic.graphs.firstOrNull;
        final graph = selected?.graph;
        return AlertDialog(
          key: const Key('route-details'),
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          title: Text(s.routeDetails),
          content: SizedBox(
            width: 460,
            child: selected == null || graph == null
                ? Text(s.routeEmpty)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (traffic.paused) ...[
                        Text(
                          s.routeSingleMode,
                          style: theme.textTheme.titleSmall,
                        ),
                        ResumeGraphs(store),
                      ],
                      if (traffic.graphs.length == 1)
                        Text(graph.name, style: theme.textTheme.titleLarge)
                      else
                        DropdownButton<String>(
                          key: const Key('route-details-select'),
                          isExpanded: true,
                          value: graph.id,
                          items: [
                            for (final entry in traffic.graphs)
                              DropdownMenuItem(
                                value: entry.graph.id,
                                child: Text(
                                  entry.graph.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (id) => setState(() => _id = id),
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (selected.isDefault)
                            RouteTag(s.routeDefault, accent: true),
                          Text(
                            trafficLabel(s, traffic, selected.total),
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        selected.isDefault
                            ? s.routeCatchAll(graph.name)
                            : selected.sites.isEmpty
                            ? s.routeUnassigned
                            : s.routeOnlySites,
                        style: theme.textTheme.bodySmall,
                      ),
                      if (selected.sites.isNotEmpty)
                        ExpansionTile(
                          key: ValueKey(graph.id),
                          tilePadding: EdgeInsets.zero,
                          title: Text(
                            s.routeSiteCount(selected.sites.length),
                            style: theme.textTheme.labelLarge,
                          ),
                          expandedAlignment: Alignment.centerLeft,
                          children: [
                            SelectableText(
                              selected.sites.join('\n'),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      const SizedBox(height: 16),
                      ListenableBuilder(
                        listenable: widget.state.access,
                        builder: (_, _) {
                          final warning = accessWarning(
                            s,
                            widget.state.access,
                            graph,
                          );
                          if (warning != null) return Text(warning);
                          final snapshot = widget.state.access.snapshot;
                          final grouped = snapshot?.decision(graph);
                          if (grouped != null) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                RouteRepair(state: widget.state, graph: graph),
                                AutomaticRoutes(
                                  state: widget.state,
                                  decision: grouped,
                                  dns: snapshot?.decision(graph, 'dns'),
                                  flows: traffic.available ? selected : null,
                                  enabled:
                                      !traffic.paused &&
                                      traffic.running &&
                                      snapshot?.running == true,
                                ),
                              ],
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                s.routeFallback,
                                style: theme.textTheme.titleSmall,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                s.routeFallbackHint(
                                  timeoutLabel(s, graph.timeoutMs),
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 8),
                              for (final (rank, pin) in graph.chain.indexed)
                                _PinRow(
                                  state: widget.state,
                                  traffic: traffic,
                                  rank: rank,
                                  pin: pin,
                                  counts: selected.at(pin),
                                  wires: selected.activeWires(pin),
                                ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      Text(s.routeStatsHint, style: theme.textTheme.bodySmall),
                    ],
                  ),
          ),
          actions: [
            if (graph != null)
              TextButton.icon(
                icon: const Icon(Icons.edit_outlined, size: 18),
                onPressed: () =>
                    showGraphEditor(context, widget.state, graph: graph),
                label: Text(s.routeEdit),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(s.close),
            ),
          ],
        );
      },
    );
  }
}

class _PinRow extends StatelessWidget {
  const _PinRow({
    required this.state,
    required this.traffic,
    required this.rank,
    required this.pin,
    required this.counts,
    required this.wires,
  });

  final ProxyState state;
  final RouteTraffic traffic;
  final int rank;
  final NodeTarget pin;
  final RouteCounts counts;
  final String wires;

  @override
  Widget build(BuildContext context) {
    final code = pinCountry(state, pinNode(state, pin), pin);
    final s = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = counts.open > 0;
    return Container(
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: active
            ? scheme.primaryContainer.withValues(alpha: .5)
            : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          CountryFlagBadge(code: code, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${rank == 0 ? s.routePrimary : s.routeBackup(rank)} · ${pinPlace(context, code)}',
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  '${pin.endpoint.address} · ${pin.endpoint.transport.label}',
                  style: theme.textTheme.bodySmall,
                ),
                if (traffic.running && wires.isNotEmpty) Text(wires),
                if (traffic.running && traffic.available)
                  Text(
                    s.routeCounts(counts.routes, counts.open),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: active ? scheme.primary : scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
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
