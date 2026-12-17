import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/adaptive_access.dart';
import '../../models/graph_draft.dart';
import '../../models/node_model.dart';
import '../../models/route_graph.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../services/build_capabilities.dart';
import '../../services/website_rules.dart';
import 'common.dart';
import 'pin_info.dart';

Future<String?> showGraphEditor(
  BuildContext context,
  ProxyState state, {
  RouteGraph? graph,
  NodeTarget? first,
}) async {
  final integrated =
      state.websiteRules.supportsGraphEditor &&
      !BuildCapabilities.usesPacketTunnel;
  if (integrated && state.access.snapshot == null) {
    await state.access.read(afterEdit: true);
    if (!context.mounted) return null;
    if (state.access.snapshot == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.accessStatusUnknown)));
      return null;
    }
  }
  final snapshot = integrated ? state.access.snapshot : null;
  return showDialog<String>(
    context: context,
    requestFocus: true,
    builder: (_) => GraphEditor(
      state: state,
      graph: graph,
      first: first,
      snapshot: snapshot,
    ),
  );
}

class GraphEditor extends StatefulWidget {
  const GraphEditor({
    super.key,
    required this.state,
    required this.snapshot,
    this.graph,
    this.first,
  });
  final ProxyState state;
  final AccessSnapshot? snapshot;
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
  late final _draft = GraphDraft(
    previous: widget.graph,
    first: widget.first,
    snapshot: widget.snapshot,
    secure: widget.state.config.secureTransport,
  );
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
        _draft.rows.length == (widget.first == null ? 0 : 1) &&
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

  Future<void> _pick({int? rank, List<NodeTarget>? replacing}) async {
    final removed = {
      for (final pin in replacing ?? const <NodeTarget>[]) pin.key,
    };
    final selected = await showDialog<List<NodeTarget>>(
      context: context,
      builder: (_) => _EndpointPicker(
        state: widget.state,
        snapshot: _draft.snapshot,
        capacity: _draft.remaining + removed.length,
        excluded: [
          for (final pin in _draft.pins)
            if (!removed.contains(pin.key)) pin,
        ],
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _error = null;
      if (rank == null) {
        _draft.rows.add(selected);
      } else if (replacing == null) {
        _draft.rows[rank].addAll(selected);
      } else {
        final row = _draft.rows[rank];
        final start = row.indexOf(replacing.first);
        row.replaceRange(start, start + replacing.length, selected);
      }
    });
  }

  void _remove(int index, List<NodeTarget> group) {
    setState(() {
      final row = _draft.rows[index]..removeWhere(group.contains);
      if (row.isEmpty) _draft.rows.removeAt(index);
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
      chain: _draft.pins,
      timeoutMs: _timeout,
    );
    final integrated = _draft.snapshot != null;
    final error = await store.saveGraph(
      graph,
      makeDefault: _default,
      edit: integrated ? _draft.edit(graph.id, makeDefault: _default) : null,
    );
    if (integrated &&
        (error == null || error == WebsiteRuleError.graphConflict)) {
      await widget.state.access.read(afterEdit: true);
    }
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
    final view = _draft.snapshot;
    final error = view == null
        ? await store.deleteGraph(graph.id)
        : await store.deleteReviewedGraph(graph, view.generation);
    if (view != null && error == null) {
      await widget.state.access.read(afterEdit: true);
    }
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
    final rows = _draft.rows;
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
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: Text(s.routeOrder, style: theme.textTheme.titleSmall),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add, size: 18),
                  onPressed: _busy || _draft.remaining == 0
                      ? null
                      : () => _pick(),
                  label: Text(s.routeAddHop),
                ),
              ],
            ),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  widget.state.nodes.isEmpty ? s.websiteNoNodes : s.routeEmpty,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final (i, row) in rows.indexed) ...[
              const SizedBox(height: 6),
              _HopEditor(
                pins: row,
                state: widget.state,
                rank: i,
                count: rows.length,
                onTap: _busy ? null : (pins) => _pick(rank: i, replacing: pins),
                onRank: _busy
                    ? null
                    : (rank) => setState(() => _draft.move(i, rank)),
                remove: _busy ? null : (pins) => _remove(i, pins),
                addPeer:
                    _busy || _draft.remaining == 0 || _draft.snapshot == null
                    ? null
                    : () => _pick(rank: i),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              _draft.snapshot == null ? s.routeOrderedHint : s.routeNodeHint,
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
                rows.isNotEmpty &&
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
    required this.pins,
    required this.state,
    required this.rank,
    required this.count,
    required this.onTap,
    required this.onRank,
    required this.remove,
    required this.addPeer,
  });
  final List<NodeTarget> pins;
  final ProxyState state;
  final int rank, count;
  final ValueChanged<List<NodeTarget>>? onTap, remove;
  final ValueChanged<int>? onRank;
  final VoidCallback? addPeer;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    String label(int i) => i == 0 ? s.routePrimary : s.routeBackup(i);
    final groups = nodeRuns(pins);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label(rank),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
                if (count > 1 || addPeer != null)
                  PopupMenuButton<int>(
                    key: ValueKey('route-rank-$rank'),
                    icon: const Icon(Icons.more_horiz),
                    tooltip: s.routeSetPriority,
                    enabled: onRank != null,
                    onSelected: (i) =>
                        i < 0 ? addPeer?.call() : onRank?.call(i),
                    itemBuilder: (context) => [
                      if (count > 1)
                        for (var i = 0; i < count; i++)
                          CheckedPopupMenuItem(
                            value: i,
                            checked: rank == i,
                            child: Text(label(i)),
                          ),
                      if (addPeer != null)
                        PopupMenuItem(value: -1, child: Text(s.routeAddPeer)),
                    ],
                  ),
              ],
            ),
          ),
          for (final group in groups)
            ListTile(
              visualDensity: VisualDensity.compact,
              contentPadding: const EdgeInsetsDirectional.only(
                start: 12,
                end: 4,
              ),
              title: HopLabel(
                group.first,
                state,
                pinned: group.length == 1,
                subtitle: _endpoints(group),
              ),
              subtitle:
                  state.nodes.isNotEmpty &&
                      group.any((pin) => pinNode(state, pin) == null)
                  ? Text(
                      s.routePinMissing,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    )
                  : null,
              trailing: IconButton(
                tooltip: s.routeRemoveHop,
                onPressed: remove == null ? null : () => remove!(group),
                icon: const Icon(Icons.close, size: 18),
              ),
              onTap: onTap == null ? null : () => onTap!(group),
            ),
        ],
      ),
    );
  }
}

String _endpoints(List<NodeTarget> pins) => [
  if (pins.first.displayName != pins.first.endpoint.address &&
      pins.first.nodeId != pins.first.endpoint.host)
    pins.first.endpoint.host,
  for (final p in pins) '${p.endpoint.transport.label} ${p.endpoint.port}',
].join(' · ');

class _EndpointPicker extends StatefulWidget {
  const _EndpointPicker({
    required this.state,
    required this.excluded,
    required this.capacity,
    required this.snapshot,
  });
  final ProxyState state;
  final List<NodeTarget> excluded;
  final int capacity;
  final AccessSnapshot? snapshot;
  @override
  State<_EndpointPicker> createState() => _EndpointPickerState();
}

class _EndpointPickerState extends State<_EndpointPicker> {
  String _query = '';
  NodeInfo? _checking;
  late final _used = {
    for (final pin in widget.excluded) socketKey(pin.endpoint),
  };

  List<NodeTarget> _ports(NodeInfo node) {
    final local = [
      for (final ep in widget.state.endpointsOf(node))
        NodeTarget(node.nodeId, ep),
    ];
    return (widget.snapshot?.withVerifiedPaths(local) ?? local)
        .where((pin) => !_used.contains(socketKey(pin.endpoint)))
        .toList();
  }

  Future<void> _select(NodeInfo node, List<NodeTarget> pins) async {
    final state = widget.state;
    if (widget.snapshot != null && !state.quicSupportOf(node).known) {
      setState(() => _checking = node);
      await state.confirmQuicSupport(node);
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      setState(() => _checking = null);
      if (!state.nodes.contains(node)) return;
      pins = _ports(node);
    }
    if (pins.isNotEmpty && pins.length <= widget.capacity) {
      Navigator.pop(context, pins);
    }
  }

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
                  final options = <(NodeInfo, List<NodeTarget>)>[];
                  for (final node in state.nodes) {
                    final pins = _ports(node);
                    if (pins.isEmpty ||
                        !'${node.nodeId} ${node.region} ${_endpoints(pins)}'
                            .toLowerCase()
                            .contains(_query)) {
                      continue;
                    }
                    if (widget.snapshot != null) {
                      options.add((node, pins));
                    } else {
                      for (final pin in pins) {
                        options.add((node, [pin]));
                      }
                    }
                  }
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
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: options.length,
                    itemBuilder: (context, i) {
                      final (node, pins) = options[i];
                      final fits = pins.length <= widget.capacity;
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                        ),
                        title: HopLabel(
                          pins.first,
                          state,
                          pinned: pins.length == 1,
                          subtitle: _endpoints(pins),
                        ),
                        subtitle: fits ? null : Text(s.routeChooseOne),
                        onTap: !fits || _checking != null
                            ? null
                            : () => _select(node, pins),
                        trailing: _checking == node
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : pins.length == 1
                            ? const Icon(Icons.add, size: 19)
                            : PopupMenuButton<NodeTarget>(
                                enabled: _checking == null,
                                tooltip: s.routePickCarrier,
                                key: ValueKey(('carrier', pins.first.key)),
                                icon: const Icon(Icons.expand_more),
                                onSelected: (pin) =>
                                    Navigator.pop(context, [pin]),
                                itemBuilder: (context) => [
                                  for (final pin in pins)
                                    PopupMenuItem(
                                      value: pin,
                                      child: Text(
                                        '${pin.endpoint.transport.label} · ${pin.endpoint.address}',
                                      ),
                                    ),
                                ],
                              ),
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
