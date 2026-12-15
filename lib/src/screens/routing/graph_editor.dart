import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/route_graph.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../services/website_rules.dart';
import 'common.dart';
import 'pin_info.dart';

Future<String?> showGraphEditor(
  BuildContext context,
  ProxyState state, {
  RouteGraph? graph,
  NodeTarget? first,
}) => showDialog<String>(
  context: context,
  requestFocus: true,
  builder: (_) => GraphEditor(state: state, graph: graph, first: first),
);

class GraphEditor extends StatefulWidget {
  const GraphEditor({super.key, required this.state, this.graph, this.first});
  final ProxyState state;
  final RouteGraph? graph;
  final NodeTarget? first;

  @override
  State<GraphEditor> createState() => _GraphEditorState();
}

class _GraphEditorState extends State<GraphEditor> {
  WebsiteRules get store => widget.state.websiteRules;
  late final _name = TextEditingController(text: widget.graph?.name);
  final _nameFocus = FocusNode(debugLabel: 'New route graph name');
  Animation<double>? _opening;
  late final _chain = <NodeTarget>[?widget.first, ...?widget.graph?.chain];
  late int _timeout = widget.graph?.timeoutMs ?? 3000;
  late bool _default = widget.graph == null
      ? store.graphs.isEmpty
      : store.defaultId == widget.graph!.id;
  bool _busy = false;
  WebsiteRuleError? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.graph != null || _opening != null) return;
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.isCompleted) return;
    _opening = animation..addStatusListener(_onEntry);
  }

  void _onEntry(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _opening?.removeStatusListener(_onEntry);
    // The platform may disconnect the first IME client during the route
    // transition. Only reclaim an empty dialog, never another control.
    if (_name.text.isEmpty &&
        _chain.length == (widget.first == null ? 0 : 1) &&
        _nameFocus.enclosingScope?.hasPrimaryFocus == true &&
        ModalRoute.isCurrentOf(context) == true) {
      _nameFocus.requestFocus();
    }
  }

  @override
  void dispose() {
    _opening?.removeStatusListener(_onEntry);
    _nameFocus.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick([int? index]) async {
    final selected = await showDialog<NodeTarget>(
      context: context,
      builder: (_) => _EndpointPicker(
        state: widget.state,
        excluded: {
          for (final (i, node) in _chain.indexed)
            if (i != index) node.key,
        },
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _error = null;
      if (index == null) {
        _chain.add(selected);
      } else {
        _chain[index] = selected;
      }
    });
  }

  void _move(int index, int rank) {
    setState(() {
      final node = _chain.removeAt(index);
      _chain.insert(rank, node);
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final graph = RouteGraph(
      id:
          widget.graph?.id ??
          'r${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      name: _name.text.trim(),
      chain: _chain,
      timeoutMs: _timeout,
    );
    final error = await store.saveGraph(graph, makeDefault: _default);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(graph.id);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _delete() async {
    final s = context.l10n;
    final graph = widget.graph!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.routeDeleteConfirm(graph.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(s.routeDelete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final error = await store.deleteGraph(graph.id);
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final graph = widget.graph;
    final compact = MediaQuery.sizeOf(context).width < 520;
    final view = widget.state.access.snapshot;
    final expanded = view?.withVerifiedPaths(_chain);
    final binding = graph == null || view?.settings(graph.id) == null
        ? null
        : view?.selection(graph.id);
    final pinned = graph != null && store.defaultId == graph.id;
    final referenced = graph != null && store.referenced(graph.id);
    final times = ({1000, 2000, 3000, 5000, 8000, 10000, _timeout}.toList()
      ..sort());
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      scrollable: true,
      title: Text(graph == null ? s.routeNew : s.routeEdit),
      content: SizedBox(
        width: 510,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              focusNode: _nameFocus,
              enabled: !_busy,
              autofocus: graph == null,
              maxLength: 64,
              decoration: InputDecoration(
                labelText: s.routeName,
                prefixIcon: const Icon(Icons.account_tree_outlined),
                counterText: '',
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            if (graph != null) ...[
              const SizedBox(height: 6),
              SelectableText(
                'ID · ${graph.id}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: Text(s.routeOrder, style: theme.textTheme.titleSmall),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add, size: 18),
                  onPressed: _busy || _chain.length >= 8 ? null : () => _pick(),
                  label: Text(s.routeAddHop),
                ),
              ],
            ),
            if (expanded != null && expanded.length > _chain.length)
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _chain
                          ..clear()
                          ..addAll(expanded);
                      }),
                icon: const Icon(Icons.playlist_add),
                label: Text(s.accessAddPaths),
              ),
            if (binding != null && !binding.matchesPins(_chain))
              Text(
                s.accessReviewGraph,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            if (_chain.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  widget.state.nodes.isEmpty ? s.websiteNoNodes : s.routeEmpty,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final (i, node) in _chain.indexed) ...[
              const SizedBox(height: 6),
              _HopEditor(
                node: node,
                state: widget.state,
                compact: compact,
                rank: i,
                count: _chain.length,
                onTap: _busy ? null : () => _pick(i),
                onRank: _busy ? null : (rank) => _move(i, rank),
                remove: _busy ? null : () => setState(() => _chain.removeAt(i)),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              s.routeOrderedHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            DropdownButtonFormField<int>(
              initialValue: _timeout,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: s.routeTimeout,
                prefixIcon: const Icon(Icons.timer_outlined),
              ),
              items: [
                for (final ms in times)
                  DropdownMenuItem(value: ms, child: Text(timeoutLabel(s, ms))),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _timeout = value ?? _timeout),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _default,
              onChanged: pinned || _busy
                  ? null
                  : (v) => setState(() => _default = v ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(s.routeMakeDefault),
            ),
            if (referenced)
              Text(
                s.routeInUse,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            if (_error != null)
              Text(
                routeError(s, _error!),
                style: TextStyle(color: theme.colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        if (graph != null && !referenced)
          TextButton(
            onPressed: _busy ? null : _delete,
            child: Text(
              s.routeDelete,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        ValueListenableBuilder(
          valueListenable: _name,
          child: Text(s.save),
          builder: (context, value, child) {
            final name = value.text.trim();
            final canSave =
                !_busy &&
                _chain.isNotEmpty &&
                name.isNotEmpty &&
                (name.length * 3 <= 256 || utf8.encode(name).length <= 256);
            return FilledButton(
              onPressed: canSave ? _save : null,
              child: child,
            );
          },
        ),
      ],
    );
  }
}

class _HopEditor extends StatelessWidget {
  const _HopEditor({
    required this.node,
    required this.state,
    required this.compact,
    required this.rank,
    required this.count,
    required this.onTap,
    required this.onRank,
    required this.remove,
  });
  final NodeTarget node;
  final ProxyState state;
  final bool compact;
  final int rank, count;
  final VoidCallback? onTap, remove;
  final ValueChanged<int>? onRank;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    String labelFor(int index) =>
        index == 0 ? s.routePrimary : s.routeBackup(index);
    final title = labelFor(rank);
    final stale = state.nodes.isNotEmpty && pinNode(state, node) == null;
    final label = InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: HopLabel(
                node,
                state,
                subtitle:
                    '${node.endpoint.transport.label} · ${node.endpoint.address}',
              ),
            ),
            const Icon(Icons.edit_outlined, size: 17),
          ],
        ),
      ),
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (count > 1)
          PopupMenuButton<int>(
            key: ValueKey('route-rank-$rank'),
            tooltip: s.routeSetPriority,
            icon: const Icon(Icons.format_list_numbered_rounded, size: 20),
            enabled: onRank != null,
            onSelected: onRank,
            itemBuilder: (context) => [
              for (var i = 0; i < count; i++)
                CheckedPopupMenuItem(
                  value: i,
                  checked: rank == i,
                  child: Text(labelFor(i)),
                ),
            ],
          ),
        IconButton(
          onPressed: remove,
          tooltip: s.routeRemoveHop,
          icon: const Icon(Icons.close, size: 18),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (compact)
                  Expanded(
                    child: Text(title, style: theme.textTheme.labelMedium),
                  )
                else ...[
                  Text(title, style: theme.textTheme.labelMedium),
                  Expanded(child: label),
                ],
                actions,
              ],
            ),
            if (compact) label,
            if (stale)
              Text(
                s.websiteNodeMissing,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EndpointPicker extends StatefulWidget {
  const _EndpointPicker({required this.state, required this.excluded});
  final ProxyState state;
  final Set<RouteKey> excluded;
  @override
  State<_EndpointPicker> createState() => _EndpointPickerState();
}

class _EndpointPickerState extends State<_EndpointPicker> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final state = widget.state;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(s.routePick),
      content: SizedBox(
        width: 440,
        height: 390,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: InputDecoration(
                labelText: s.routeSearch,
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListenableBuilder(
                listenable: state,
                builder: (context, _) {
                  final options = <NodeTarget>[
                    for (final node in state.nodes)
                      for (final e in state.endpointsOf(node))
                        if (!widget.excluded.any(
                              (key) =>
                                  key.$2 == e.host &&
                                  key.$3 == e.port &&
                                  key.$4 == e.transport,
                            ) &&
                            '${node.nodeId} ${node.region} ${e.label} ${e.transport.label}'
                                .toLowerCase()
                                .contains(_query))
                          NodeTarget(node.nodeId, e),
                  ];
                  if (options.isEmpty) {
                    return Center(
                      child: Text(
                        state.nodes.isEmpty
                            ? s.websiteNoNodes
                            : s.websiteNoMatches,
                      ),
                    );
                  }
                  return ListView.builder(
                    itemCount: options.length,
                    itemBuilder: (context, i) {
                      final node = options[i];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 6,
                        ),
                        title: HopLabel(
                          node,
                          state,
                          subtitle: node.endpoint.address,
                        ),
                        trailing: RouteTag(
                          node.endpoint.transport.label,
                          accent: node.endpoint.isQuic,
                        ),
                        onTap: () => Navigator.of(context).pop(node),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
      ],
    );
  }
}
