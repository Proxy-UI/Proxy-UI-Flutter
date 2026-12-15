import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/adaptive_access.dart';
import '../../models/route_graph.dart';
import '../../models/upstream_endpoint.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../services/adaptive_access.dart';
import 'common.dart';

part 'access_editor.dart';

String qualityLabel(
  AppLocalizations s,
  ForwardingQuality quality,
  bool skipsIsolated,
) => switch (quality) {
  ForwardingQuality.healthy => s.accessHealthy,
  ForwardingQuality.degraded => s.accessDegraded,
  ForwardingQuality.isolated =>
    skipsIsolated ? s.accessIsolated : s.accessWouldIsolate,
  ForwardingQuality.halfOpen => s.accessTrial,
  ForwardingQuality.unknown => s.routeUnknown,
};

String _message(AppLocalizations s, AccessFailure error) => switch (error) {
  AccessFailure.unsupported => s.accessUnknown,
  AccessFailure.conflict => s.accessConflict,
  AccessFailure.minimum => s.accessMinimum,
  AccessFailure.invalid => s.accessInvalid,
  AccessFailure.offline => s.routeStartHint,
  AccessFailure.storage => s.websiteStoreError,
};

String _decision(AppLocalizations s, String reason) => switch (reason) {
  'higher_version' => s.accessHigher,
  'alternative_isolated' => s.accessAvoid,
  'alternative_degraded' => s.accessBetter,
  'alternative_unavailable' => s.accessFailover,
  'faster_response' => s.accessFaster,
  'management_binding' => s.accessBound,
  'saved_order' => s.accessOrder,
  'no_candidate' => s.accessUnavailable,
  _ => s.routeUnknown,
};

String _wire(AppLocalizations s, String? value) => switch (value) {
  'v3' => 'v3',
  'legacy' => 'legacy',
  _ => s.routeUnknown,
};

class AccessPanel extends StatelessWidget {
  const AccessPanel({super.key, required this.state});
  final ProxyState state;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final store = state.access;
    final view = store.snapshot;
    if (view == null) {
      return Column(
        children: [
          if (store.loadError case final error?) ...[
            Text(_message(s, error)),
            TextButton(onPressed: store.read, child: Text(s.retry)),
          ] else
            const LinearProgressIndicator(),
        ],
      );
    }
    final graphs = state.websiteRules.graphs;
    final configured = state.configuredEndpoint;
    final saved = view.selection(null)?.candidates.firstOrNull?.pin;
    final other =
        saved != null &&
        (configured == null || !sameSocket(configured, saved.endpoint));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(
          s.accessHeading,
          large: true,
          subtitle: s.accessIntro,
          trailing: IconButton(
            tooltip: MaterialLocalizations.of(context)
                .refreshIndicatorSemanticLabel,
            onPressed: store.busy ? null : store.read,
            icon: const Icon(Icons.refresh),
          ),
        ),
        const SizedBox(height: 12),
        if (!view.running) Text(s.routeStartHint),
        if (state.websiteRules.policy.mode == ProbeMode.carrier)
          Text(s.accessCarrierOnly),
        if (other)
          _ScopeCard(
            state: state,
            view: view,
            savedOnly: true,
            title: s.accessOther,
          ),
        _ScopeCard(
          state: state,
          view: view,
          title: s.accessUpstream,
          replace: other,
        ),
        const SizedBox(height: 20),
        SectionHeading(s.routeGraphs, subtitle: s.accessQualityHint),
        if (state.websiteRules.graphsPaused) Text(s.accessPaused),
        for (final graph in graphs)
          _ScopeCard(
            key: ValueKey(graph.id),
            state: state,
            view: view,
            title: graph.name,
            graph: graph,
          ),
        for (final stale in view.graphs)
          if (!graphs.any((g) => g.id == stale['id']))
            ListTile(
              title: Text(stale['id'] as String),
              subtitle: Text(s.accessUnbound),
              trailing: TextButton(
                onPressed: store.busy
                    ? null
                    : () async {
                        final error = await store.apply(
                          view.update(
                            view.edit(
                              graphId: stale['id'] as String,
                              settings: null,
                            ),
                          ),
                        );
                        if (error != null && context.mounted) {
                          _report(context, error);
                        }
                      },
                child: Text(s.websiteRemove),
              ),
            ),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: const Icon(Icons.verified_outlined),
            title: Text(s.accessTest),
            subtitle: Text(
              (view.policy['test_source'] as Map?)?['url'] as String? ??
                  s.accessPassive,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: store.busy
                ? null
                : () => showDialog<void>(
                    context: context,
                    builder: (_) => _TestSourceEditor(store: store, view: view),
                  ),
          ),
        ),
      ],
    );
  }
}

void _report(BuildContext context, AccessFailure error) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(_message(context.l10n, error))));
}

class _ScopeCard extends StatelessWidget {
  const _ScopeCard({
    super.key,
    required this.state,
    required this.view,
    required this.title,
    this.graph,
    this.replace = false,
    this.savedOnly = false,
  });
  final ProxyState state;
  final AccessSnapshot view;
  final String title;
  final RouteGraph? graph;
  final bool replace, savedOnly;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final id = graph?.id;
    final settings = replace ? null : view.settings(id);
    final decisions = replace
        ? const <AccessSelection>[]
        : view.selections.where((d) => d.graphId == id).toList();
    final first = decisions.firstOrNull;
    final endpoint = savedOnly
        ? first?.candidates.firstOrNull?.pin.endpoint
        : state.configuredEndpoint;
    final changed =
        graph != null &&
        settings != null &&
        first != null &&
        (!first.bound || !first.matches(graph!));
    final mode = settings == null
        ? s.accessExisting
        : id != null
        ? settings['quality_failover'] == true
              ? s.accessQualityRouting
              : s.accessObserve
        : settings['mode'] == 'auto'
        ? s.accessAuto
        : s.accessFixed;
    final subtitle = [
      if (graph == null) endpoint?.label ?? s.accessChooseNode,
      mode,
      if (changed) s.accessUnbound,
      if (savedOnly) s.accessInactive,
      if (replace) s.accessReplace,
    ];
    final canEdit = graph != null || endpoint != null;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          ListTile(
            title: Text(title),
            subtitle: Text(subtitle.join(' · ')),
            trailing: IconButton(
              tooltip: s.accessConfigure,
              icon: const Icon(Icons.tune),
              onPressed: state.access.busy || !canEdit
                  ? null
                  : () => showDialog<void>(
                      context: context,
                      builder: (_) => _AccessEditor(
                        state: state,
                        view: view,
                        graph: graph,
                        endpoint: endpoint,
                        settings: settings,
                        replace: replace,
                        title: title,
                      ),
                    ),
            ),
          ),
          if (decisions.isNotEmpty && !changed) const Divider(height: 1),
          if (!changed)
            for (final selection in decisions)
              _Decision(
                state: state,
                selection: selection,
                running: view.running && selection.bound,
              ),
        ],
      ),
    );
  }
}

class _Decision extends StatelessWidget {
  const _Decision({
    required this.state,
    required this.selection,
    required this.running,
  });
  final ProxyState state;
  final AccessSelection selection;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final paused = selection.graphId != null && state.websiteRules.graphsPaused;
    final view = state.access.snapshot;
    final canRefresh = view?.settings(selection.graphId) != null;
    final skips = view?.skipsIsolated(selection.graphId) == true;
    final current = running && !paused ? selection.choice : null;
    final service = selection.service == 'control'
        ? s.accessControl
        : selection.service.toUpperCase();
    final label = paused
        ? s.accessPaused
        : !running && selection.bound
        ? s.routeStartHint
        : current == null
        ? (selection.bound ? s.accessUnavailable : s.accessInactive)
        : [
            current.pin.endpoint.transport.label,
            current.pin.endpoint.address,
            _wire(s, current.wire),
            if (selection.service != 'control')
              qualityLabel(s, current.quality, skips),
          ].join(' · ');
    return ExpansionTile(
      key: PageStorageKey((selection.graphId, selection.service)),
      title: Text(service, style: Theme.of(context).textTheme.labelLarge),
      subtitle: Text(label),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (running && !paused)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(_decision(s, selection.reason)),
          ),
        for (final path in selection.candidates)
          _PathRow(
            path: path,
            chosen: path == current,
            management: selection.service == 'control',
            skipsIsolated: skips,
            refresh: canRefresh && running && !paused && !state.access.busy
                ? () async {
                    final result = await state.access.refreshNode(
                      path.pin.nodeId,
                    );
                    if (result != null && context.mounted) {
                      _report(context, result);
                    }
                  }
                : null,
          ),
      ],
    );
  }
}

class _PathRow extends StatelessWidget {
  const _PathRow({
    required this.path,
    required this.chosen,
    required this.management,
    required this.skipsIsolated,
    required this.refresh,
  });
  final AccessPath path;
  final bool chosen, management, skipsIsolated;
  final VoidCallback? refresh;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final ep = path.pin.endpoint;
    final entry = path.identityFailure
        ? s.accessAuth
        : switch (path.reachable) {
            true => s.routeReachable,
            false => s.healthUnreachable,
            null => s.routeUnknown,
          };
    final details = [
      '${s.accessCheck} · $entry',
      if (!management)
        '${s.accessTraffic} · ${qualityLabel(s, path.quality, skipsIsolated)}',
      if (path.advertised) s.accessAdvertised,
      if (path.congested) s.accessCongested,
      if (path.failures > 0)
        '${s.accessTimeouts} ${path.failures} · ${s.accessTargets} ${path.targets}',
      if (path.lastCheck case final age?)
        '${s.accessLast} ${s.routeSeconds(age ~/ 1000)}',
      if (path.retry case final wait?)
        '${s.accessRetry} ${s.routeSeconds((wait / 1000).ceil())}',
      if (path.p90 case final ms?) 'P90 ${s.routeMillis(ms)}',
    ];
    return ListTile(
      leading: Icon(
        chosen ? Icons.check_circle : Icons.circle_outlined,
        color: chosen ? scheme.primary : null,
        size: 19,
      ),
      title: Text(
        '${path.tier + 1} · ${ep.transport.label} · ${ep.address} · ${_wire(s, path.wire)}',
      ),
      subtitle: Text(details.join('   ')),
      trailing: IconButton(
        tooltip: s.accessRecheck,
        onPressed: refresh,
        icon: const Icon(Icons.refresh),
      ),
    );
  }
}
