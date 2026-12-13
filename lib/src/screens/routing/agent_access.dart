import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../providers/proxy_provider.dart';
import '../../services/local_controller.dart';
import '../subscription_page.dart';
import 'common.dart';

class AgentAccess extends StatefulWidget {
  const AgentAccess({super.key, required this.state});
  final ProxyState state;
  @override
  State<AgentAccess> createState() => _AgentAccessState();
}

class _Operation {
  const _Operation(
    this.label,
    this.icon,
    this.tool,
    this.request, {
    this.args = const {},
    this.body,
  });
  final String label;
  final IconData icon;
  final String tool;
  final String request;
  final Map<String, Object?> args;
  final Map<String, Object?>? body;

  String sample(bool rest) {
    const pretty = JsonEncoder.withIndent('  ');
    if (!rest) return pretty.convert({'name': tool, 'arguments': args});
    final payload = body ?? args;
    return request.startsWith('GET ') ||
            request.startsWith('DELETE /v1/routes/') ||
            payload.isEmpty
        ? request
        : '$request\n\n${pretty.convert(payload)}';
  }
}

class _AgentAccessState extends State<AgentAccess> {
  int _selected = 0;
  bool _rest = false;

  List<_Operation> _operations(AppLocalizations s) {
    final state = widget.state;
    final store = state.websiteRules;
    final graph = store.graph(store.defaultId) ?? store.graphs.firstOrNull;
    final id = graph?.id ?? 'work';
    final chain =
        graph?.chain
            .map(
              (node) => {
                'node_id': node.nodeId,
                'transport': node.endpoint.transport.name,
              },
            )
            .toList() ??
        [
          for (final node
              in state.nodes
                  .where((n) => state.endpointsOf(n).isNotEmpty)
                  .take(2))
            {
              'node_id': node.nodeId,
              'transport': state.endpointsOf(node).first.transport.name,
            },
        ];
    if (chain.isEmpty) chain.add({'node_id': 'node-a', 'transport': 'tcp'});
    const site = 'api.example.org:443';
    final policy = store.policy;
    final input = {
      'id': id,
      'name': graph?.name ?? 'Work',
      'chain': chain,
      'connect_timeout_ms': graph?.timeoutMs ?? 3000,
    };
    return [
      _Operation(
        s.routeAgentStatus,
        Icons.monitor_heart_outlined,
        'get_probe_scheduler',
        'GET /v1/scheduler',
      ),
      _Operation(
        s.usageTitle,
        Icons.bar_chart_rounded,
        'get_traffic_usage',
        'GET /v1/usage',
      ),
      _Operation(
        s.routeProbe,
        Icons.radar_rounded,
        'run_node_probe',
        'POST /v1/probes',
        args: {'scope': 'active'},
      ),
      _Operation(
        s.routeAgentHealth,
        Icons.favorite_border,
        'get_node_health',
        'GET /v1/health',
      ),
      _Operation(
        s.routeSettings,
        Icons.tune,
        'set_probe_scheduler',
        'PUT /v1/scheduler',
        args: policy.toJson(),
      ),
      _Operation(
        policy.enabled ? s.routePause : s.routeResume,
        policy.enabled ? Icons.pause : Icons.schedule_rounded,
        'set_probe_scheduler',
        'PATCH /v1/scheduler',
        args: {'enabled': !policy.enabled},
      ),
      _Operation(
        s.routeAgentEvents,
        Icons.history,
        'list_probe_events',
        'GET /v1/scheduler/events?limit=10',
        args: {'limit': 10},
      ),
      _Operation(
        s.routeTest,
        Icons.manage_search_outlined,
        'resolve_route',
        'POST /v1/routes/resolve',
        args: {'host': 'api.example.org', 'port': 443},
      ),
      _Operation(
        s.routeAgentList,
        Icons.account_tree_outlined,
        'list_route_graphs',
        'GET /v1/routes',
      ),
      _Operation(
        s.routeNew,
        Icons.add,
        'set_route_graph',
        'PUT /v1/routes/example-graph',
        args: {...input, 'id': 'example-graph', 'name': 'Work'},
      ),
      _Operation(
        s.routeEdit,
        Icons.edit_outlined,
        'set_route_graph',
        'PUT /v1/routes/$id',
        args: input,
      ),
      _Operation(
        s.routeMakeDefault,
        Icons.star_outline,
        'set_default_route',
        'PUT /v1/routes/default',
        args: {'graph_id': id},
      ),
      _Operation(
        s.routeClearDefault,
        Icons.star_border_outlined,
        'set_default_route',
        'PUT /v1/routes/default',
        args: {'graph_id': null},
      ),
      _Operation(
        s.routeDelete,
        Icons.delete_outline,
        'delete_route_graph',
        'DELETE /v1/routes/$id',
        args: {'id': id},
      ),
      _Operation(
        s.routeAgentRules,
        Icons.list_alt,
        'get_proxy_state',
        'GET /v1/rules',
        args: {'include_nodes': false},
      ),
      _Operation(
        s.routeAgentBind,
        Icons.link,
        'set_website_rule',
        'PUT /v1/rules',
        args: {'site': site, 'route': 'graph', 'graph_id': id},
        body: {
          'site': site,
          'target': {'action': 'graph', 'graph_id': id},
        },
      ),
      _Operation(
        s.routeAgentUnbind,
        Icons.link_off,
        'set_website_rule',
        'DELETE /v1/rules',
        args: {'site': site, 'route': 'default'},
        body: {'site': site},
      ),
      _Operation(
        s.routeAgentNodes,
        Icons.hub_outlined,
        'get_proxy_state',
        'GET /v1/nodes',
        args: {'include_nodes': true},
      ),
      _Operation(
        s.routeAgentSwitch,
        Icons.radio_button_checked,
        'switch_node',
        'POST /v1/switch',
        args: chain.first,
      ),
      if (store.supportsGraphActions) ...[
        _Operation(
          store.graphsPaused ? s.routeResumeGraphs : s.routePauseGraphs,
          store.graphsPaused
              ? Icons.account_tree_outlined
              : Icons.pause_rounded,
          'set_route_graphs_paused',
          'PATCH /v1/routes',
          args: {'paused': !store.graphsPaused},
        ),
        _Operation(
          s.routePromote,
          Icons.push_pin_outlined,
          'promote_route_node',
          'PATCH /v1/routes/$id',
          args: {'id': id, 'node': chain.last, 'resume': false},
        ),
      ],
    ];
  }

  Future<void> _copy(String sample) async {
    final s = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Clipboard.setData(ClipboardData(text: sample));
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(s.copied)));
    } catch (_) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(s.copyFailedSelectText)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final operations = _operations(s);
    if (_selected >= operations.length) _selected = 0;
    final current = operations[_selected];
    final sample = current.sample(_rest);
    final example = RouteSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            spacing: 8,
            children: [
              Text(
                current.label,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('MCP')),
                  ButtonSegment(value: true, label: Text('REST')),
                ],
                selected: {_rest},
                onSelectionChanged: (selected) =>
                    setState(() => _rest = selected.first),
              ),
            ],
          ),
          const SizedBox(height: 14),
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: SelectableText(
                sample,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  height: 1.55,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton.icon(
              onPressed: () => _copy(sample),
              icon: const Icon(Icons.copy, size: 17),
              label: Text(s.copy),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            s.routeAgentNote,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(s.routeAgent, large: true, subtitle: s.routeAgentHint),
        const SizedBox(height: 16),
        if (LocalController.supported)
          LocalControllerCard(widget.state.localController)
        else
          RouteSurface(child: Text(s.routeAgentUnavailable)),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth < 650 ||
                MediaQuery.textScalerOf(context).scale(14) > 18) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<int>(
                    isExpanded: true,
                    initialValue: _selected,
                    menuMaxHeight: 400,
                    decoration: InputDecoration(
                      labelText: s.routeAgentAction,
                      border: const OutlineInputBorder(),
                    ),
                    items: [
                      for (final (i, op) in operations.indexed)
                        DropdownMenuItem(
                          value: i,
                          child: Text(
                            op.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => _selected = v ?? 0),
                  ),
                  const SizedBox(height: 12),
                  example,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 218,
                  height: (MediaQuery.sizeOf(context).height * .55).clamp(
                    260.0,
                    520.0,
                  ),
                  child: ListView(
                    primary: false,
                    padding: const EdgeInsetsDirectional.only(end: 10),
                    children: [
                      for (final (i, op) in operations.indexed)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            alignment: AlignmentDirectional.centerStart,
                            backgroundColor: i == _selected
                                ? scheme.secondaryContainer
                                : null,
                            foregroundColor: i == _selected
                                ? scheme.onSecondaryContainer
                                : scheme.onSurfaceVariant,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          onPressed: () => setState(() => _selected = i),
                          icon: Icon(op.icon, size: 17),
                          label: Text(op.label),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(child: example),
              ],
            );
          },
        ),
      ],
    );
  }
}
