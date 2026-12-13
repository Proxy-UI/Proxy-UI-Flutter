import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/route_graph.dart';
import '../../providers/proxy_provider.dart';
import '../../services/website_rules.dart';
import 'common.dart';
import 'probe_settings.dart';

class ProbeScheduler extends StatelessWidget {
  const ProbeScheduler({super.key, required this.state});
  final ProxyState state;

  void _scope(BuildContext context) {
    final s = context.l10n;
    final store = state.websiteRules;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(s.routeActiveScope),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        content: SizedBox(
          width: 470,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.routeScopeHint(secondsLabel(s, store.policy.grace))),
              for (final graph in store.graphs) ...[
                const SizedBox(height: 12),
                RouteSurface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              graph.name,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          RouteTag(
                            store.status.active(graph.id)
                                ? s.routeActive
                                : s.routeIdle,
                            accent: store.status.active(graph.id),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(graph.summary),
                      const SizedBox(height: 6),
                      Text(
                        s.routeConnections(
                          store.status.graphs[graph.id]?.connections ?? 0,
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.close),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final store = state.websiteRules;
    final status = store.status;
    final policy = store.policy;
    final active = store.graphs.where((g) => status.active(g.id));
    final refs = <RouteKey, List<String>>{};
    var count = 0;
    for (final graph in active) {
      for (final node in graph.chain) {
        refs.putIfAbsent(node.key, () => []).add(graph.name);
        count++;
      }
    }
    final nodes = refs.keys
        .map((k) => status.nodes[k])
        .whereType<RouteHealth>()
        .toList();
    final theme = Theme.of(context);
    final detailStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final label = !status.running
        ? s.routeOffline
        : policy.enabled
        ? s.running
        : s.routePaused;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(
          s.routeScheduler,
          large: true,
          subtitle: status.running
              ? s.routeSummary(active.length, count, refs.length)
              : s.routeStartHint,
          trailing: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.tune, size: 18),
                label: Text(s.routeSettings),
                onPressed: store.isBusy
                    ? null
                    : () => showDialog<void>(
                        context: context,
                        builder: (_) => ProbeSettings(store: store),
                      ),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.radar_rounded, size: 19),
                label: Text(s.routeProbe),
                onPressed: store.isBusy || nodes.isEmpty
                    ? null
                    : () => reportChange(
                        context,
                        store.probe(),
                        success: s.routeProbeSent,
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        RouteSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 9,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Icon(
                        Icons.sensors,
                        size: 20,
                        color: theme.colorScheme.primary,
                      ),
                      Text(
                        s.routeReachability,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      RouteTag(label, accent: status.running && policy.enabled),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.layers_outlined, size: 17),
                        label: Text(s.routeActiveScope),
                        onPressed: () => _scope(context),
                      ),
                      FilledButton.tonalIcon(
                        icon: Icon(
                          policy.enabled ? Icons.pause : Icons.schedule_rounded,
                          size: 17,
                        ),
                        label: Text(
                          policy.enabled ? s.routePause : s.routeResume,
                        ),
                        onPressed: store.isBusy
                            ? null
                            : () => reportChange(
                                context,
                                store.toggleScheduler(),
                              ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (nodes.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    store.graphs.isEmpty ? s.routeEmpty : s.routeNoActive,
                    style: theme.textTheme.bodyMedium,
                  ),
                )
              else
                LayoutBuilder(
                  builder: (context, box) {
                    final compact =
                        box.maxWidth < 630 ||
                        MediaQuery.textScalerOf(context).scale(14) > 18;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!compact)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: _Columns(
                              node: Text(s.websiteNode, style: detailStyle),
                              graphs: Text(
                                s.routeActiveScope,
                                style: detailStyle,
                              ),
                              last: Text(s.routeLastProbe, style: detailStyle),
                              next: Text(s.routeNextProbe, style: detailStyle),
                            ),
                          ),
                        for (final node in nodes) ...[
                          const Divider(height: 1),
                          _HealthRow(
                            node: node,
                            state: state,
                            names: refs[node.node.key]!,
                            compact: compact,
                          ),
                        ],
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        SectionHeading(
          s.routeRecent,
          trailing: TextButton.icon(
            onPressed: status.events.isEmpty
                ? null
                : () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(s.routeRecent),
                      scrollable: true,
                      insetPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 20,
                      ),
                      content: SizedBox(
                        width: 540,
                        child: _EventList(store: store, all: true),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(s.close),
                        ),
                      ],
                    ),
                  ),
            icon: const Icon(Icons.history, size: 18),
            label: Text(s.routeMoreEvents),
          ),
        ),
        const SizedBox(height: 10),
        RouteSurface(child: _EventList(store: store)),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.schedule,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                s.routeScheduleHint(
                  policy.interval,
                  policy.recheck,
                  policy.jitter,
                  policy.concurrency,
                ),
                style: detailStyle,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Columns extends StatelessWidget {
  const _Columns({
    required this.node,
    required this.graphs,
    required this.last,
    required this.next,
    this.details = false,
  });
  final Widget node, graphs, last, next;
  final bool details;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(flex: 5, child: node),
      const SizedBox(width: 10),
      Expanded(flex: 4, child: graphs),
      const SizedBox(width: 10),
      Expanded(flex: 4, child: last),
      const SizedBox(width: 10),
      Expanded(flex: 3, child: next),
      SizedBox(
        width: 24,
        child: details ? const Icon(Icons.info_outline, size: 18) : null,
      ),
    ],
  );
}

class _HealthRow extends StatelessWidget {
  const _HealthRow({
    required this.node,
    required this.state,
    required this.names,
    required this.compact,
  });
  final RouteHealth node;
  final ProxyState state;
  final List<String> names;
  final bool compact;

  void _details(BuildContext context) {
    final s = context.l10n;
    final store = state.websiteRules;
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(node.node.nodeId),
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        content: SizedBox(
          width: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(
                '${node.node.endpoint.address} · ${node.node.endpoint.transport.label}',
              ),
              const SizedBox(height: 10),
              Text(names.join(' · ')),
              const SizedBox(height: 14),
              HealthLabel(node),
              if (node.latencyMs != null) Text(s.routeMillis(node.latencyMs!)),
              if (node.checkedAgo != null)
                Text(s.routeAgo(secondsLabel(s, node.checkedAgo! ~/ 1000))),
              if (node.expiresIn != null && node.expiresIn! > 0)
                Text(
                  s.routeExpiry(
                    secondsLabel(s, (node.expiresIn! / 1000).ceil()),
                  ),
                ),
              if (node.nextIn != null)
                Text(
                  '${s.routeNextProbe} · ${s.routeIn(secondsLabel(s, (node.nextIn! / 1000).ceil()))}',
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(s.close),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.radar, size: 18),
            label: Text(s.routeProbe),
            onPressed: node.queued || node.probing || store.isBusy
                ? null
                : () {
                    Navigator.pop(dialog);
                    reportChange(
                      context,
                      store.probe(node: node.node),
                      success: s.routeProbeSent,
                    );
                  },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final note = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final now = DateTime.now();
    final at = node.checkedAgo == null
        ? null
        : clockLabel(now.subtract(Duration(milliseconds: node.checkedAgo!)));
    final nextAt = node.nextIn == null
        ? null
        : clockLabel(now.add(Duration(milliseconds: node.nextIn!)));
    final next = nextAt == null
        ? (node.probing
              ? s.routeProbing
              : node.queued
              ? s.routeQueued
              : s.routePaused)
        : s.routeIn(secondsLabel(s, (node.nextIn! / 1000).ceil()));
    final timing = [
      ?at,
      if (node.latencyMs != null) s.routeMillis(node.latencyMs!),
    ].join(' · ');
    final label = HopLabel(
      node.node,
      state,
      pinned: true,
      subtitle: node.node.displayName == node.node.endpoint.address
          ? node.node.endpoint.transport.label
          : '${node.node.endpoint.transport.label} · ${node.node.endpoint.address}',
    );
    final namesText = Text(
      names.join(' · '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium,
    );
    final content = compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: label),
                  const Icon(Icons.info_outline, size: 18),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(child: namesText),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: HealthLabel(node),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (timing.isNotEmpty) Text(timing, style: note),
                  Text('${s.routeNextProbe} · $next', style: note),
                ],
              ),
            ],
          )
        : _Columns(
            node: label,
            graphs: namesText,
            details: true,
            last: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HealthLabel(node),
                if (timing.isNotEmpty) Text(timing, style: note),
              ],
            ),
            next: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (nextAt != null)
                  Text(nextAt, style: theme.textTheme.titleSmall),
                Text(next, style: note),
              ],
            ),
          );
    return InkWell(
      onTap: () => _details(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: content,
      ),
    );
  }
}

class _EventList extends StatelessWidget {
  const _EventList({required this.store, this.all = false});
  final WebsiteRules store;
  final bool all;
  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final events = store.status.events.take(all ? 20 : 4);
    if (events.isEmpty) {
      return Text(s.routeNoEvents, style: theme.textTheme.bodyMedium);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, event) in events.indexed) ...[
          if (i > 0) const Divider(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                clockLabel(event.at),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                event.recovered
                    ? Icons.refresh
                    : event.outcome == 'reachable'
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                color: event.outcome == 'reachable'
                    ? theme.colorScheme.primary
                    : theme.colorScheme.error,
                size: 17,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    event.node.displayName,
                    event.node.endpoint.transport.label,
                    if (store.graph(event.graphId) case final graph?)
                      graph.name,
                    switch (event.source) {
                      'manual' => s.routeManual,
                      'scheduled' => s.routeAutomatic,
                      _ => s.routeConnection,
                    },
                    if (event.recovered)
                      s.routeRecovered
                    else
                      switch (event.outcome) {
                        'reachable' => s.routeReachable,
                        'timeout' => s.routeTimedOut,
                        _ => s.routeFailed,
                      },
                    s.routeMillis(event.latencyMs),
                  ].join(' · '),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
