import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/route_graph.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../services/website_rules.dart';
import '../../utils/toast_utils.dart';
import 'common.dart';
import 'graph_editor.dart';

class ResumeGraphs extends StatelessWidget {
  const ResumeGraphs(this.store, {super.key, this.compact = false});
  final bool compact;
  final WebsiteRules store;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    void resume() => reportChange(
      context,
      store.setGraphsPaused(false),
      success: s.routeResumed,
    );
    const icon = Icon(Icons.play_arrow_rounded, size: 18);
    return compact
        ? IconButton(
            tooltip: s.routeResumeGraphs,
            onPressed: store.isBusy ? null : resume,
            icon: icon,
          )
        : TextButton.icon(
            key: const Key('resume-graphs'),
            onPressed: store.isBusy ? null : resume,
            icon: icon,
            label: Text(s.routeResumeGraphs),
          );
  }
}

class PromoteNode extends StatelessWidget {
  const PromoteNode({
    super.key,
    required this.state,
    required this.node,
    required this.enabled,
    this.onPromoted,
  });

  final ProxyState state;
  final NodeTarget node;
  final bool enabled;
  final ValueChanged<String>? onPromoted;

  Future<void> _create(BuildContext context) async {
    final id = await showGraphEditor(context, state, first: node);
    if (id != null && context.mounted) onPromoted?.call(id);
  }

  Future<void> _choose(BuildContext context) async {
    final store = state.websiteRules;
    final s = context.l10n;
    if (store.graphs.isEmpty) {
      return _create(context);
    }
    final result = await showDialog<({String id, bool resume})>(
      context: context,
      builder: (dialog) => ListenableBuilder(
        listenable: store,
        builder: (context, _) => AlertDialog(
          title: Text(s.routePromote),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          content: SizedBox(
            width: 410,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  node.endpoint.label,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Text(s.routePromoteHint),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: store.graphs.length,
                    itemBuilder: (context, index) {
                      final graph = store.graphs[index];
                      final full = _full(graph);
                      final resume =
                          store.graphsPaused && store.referenced(graph.id);
                      return ListTile(
                        key: ValueKey('promote-${graph.id}'),
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          graph.id == store.defaultId
                              ? Icons.star_rounded
                              : Icons.account_tree_outlined,
                        ),
                        title: Text(
                          graph.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          full
                              ? s.routeFull
                              : resume
                              ? s.routePromoteResume
                              : graph.summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: full
                            ? null
                            : const Icon(Icons.vertical_align_top_rounded),
                        enabled: !full && !store.isBusy,
                        onTap: () => Navigator.pop(dialog, (
                          id: graph.id,
                          resume: resume,
                        )),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (store.graphs.length < 64)
              TextButton.icon(
                onPressed: () => Navigator.pop(dialog, (id: '', resume: false)),
                icon: const Icon(Icons.add, size: 18),
                label: Text(s.routeNew),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(s.cancel),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || result == null) return;
    if (result.id.isEmpty) {
      return _create(context);
    }
    final error = await store.promote(result.id, node, resume: result.resume);
    if (!context.mounted) return;
    if (error != null) {
      ToastUtils.showError(routeError(s, error));
      return;
    }
    onPromoted?.call(result.id);
    ToastUtils.showSuccess(
      s.routePromoted(store.graph(result.id)?.name ?? result.id),
    );
  }

  // Mirror native endpoint uniqueness. The writer rechecks under its lock.
  bool _full(RouteGraph graph) {
    if (graph.chain.length < 8) return false;
    String host(String value) =>
        value.toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    final endpoint = node.endpoint;
    return !graph.chain.any(
      (pin) =>
          pin.endpoint.transport == endpoint.transport &&
          pin.endpoint.port == endpoint.port &&
          host(pin.endpoint.host) == host(endpoint.host),
    );
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('promote-route-node'),
    icon: const Icon(Icons.vertical_align_top_rounded, size: 18),
    onPressed: enabled ? () => _choose(context) : null,
    label: Text(
      '${context.l10n.routePromote} · ${node.endpoint.transport.label}',
    ),
  );
}
