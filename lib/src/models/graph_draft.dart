import 'adaptive_access.dart';
import 'route_graph.dart';
import 'website_rule.dart';

/// Rows are priorities, not protocol labels. An automatic node contributes
/// its advertised exact pins to one row. A manually picked pin stands alone.
class GraphDraft {
  GraphDraft({
    required this.previous,
    required this.snapshot,
    required this.secure,
    NodeTarget? first,
  }) {
    final graph = previous;
    if (first != null) rows.add([first]);
    if (graph == null) return;
    final selection = snapshot?.decision(graph);
    if (selection != null) {
      for (final tier in selection.tiers) {
        rows.add([for (final path in tier) path.pin]);
      }
    } else {
      // An older editor could leave a stale binding. Never assign an old
      // index to a different node. The editor shows the actual saved order.
      for (final pin in graph.chain) {
        rows.add([pin]);
      }
    }
  }

  final RouteGraph? previous;
  final AccessSnapshot? snapshot;
  final bool secure;
  final rows = <List<NodeTarget>>[];

  List<NodeTarget> get pins => rows.expand((row) => row).toList();
  int get remaining => 8 - rows.fold(0, (count, row) => count + row.length);

  void move(int from, int to) => rows.insert(to, rows.removeAt(from));

  /// Promoting a particular carrier explicitly detaches it from a shared
  /// priority, without disturbing the other carriers or their order.
  void promote(NodeTarget pin) {
    final socket = socketKey(pin.endpoint);
    for (final row in rows) {
      row.removeWhere((p) => socketKey(p.endpoint) == socket);
    }
    rows.removeWhere((row) => row.isEmpty);
    rows.insert(0, [pin]);
  }

  /// No endpoint is authorized by a node name, a host-only match or the
  /// position of a previous pin. Existing version requirements survive edits.
  AccessMap edit(String id, {required bool makeDefault, bool resume = false}) {
    final view = snapshot!;
    final prior = view.settings(id);
    final original = prior == null
        ? const <AccessPath>[]
        : view.selection(id)?.candidates ?? const <AccessPath>[];
    final priorPins = {for (final path in original) path.pin.key};
    final advertised = {
      for (final path
          in view.selection(null)?.candidates ?? const <AccessPath>[])
        if (path.advertised) path.pin.key,
    };
    final allowed = {
      for (final index
          in (prior?['legacy_baseline'] as List? ?? const []).cast<int>())
        if (index >= 0 && index < original.length) original[index].pin.key,
    };
    final chain = pins;
    final shared = rows.any((row) => row.length > 1);
    final classic =
        prior == null &&
        !shared &&
        previous != null &&
        chain.every((pin) => previous!.chain.any((old) => old.key == pin.key));
    var offset = 0;
    final tiers = <List<int>>[];
    if (shared) {
      for (final row in rows) {
        tiers.add([for (final _ in row) offset++]);
      }
    }
    final wire = prior == null ? 'auto' : prior['wire'];
    final minimum = prior == null
        ? (secure ? 'v3' : 'legacy')
        : prior['min_wire'];
    final baseline = [
      if (wire == 'auto' && minimum == 'legacy')
        for (final (i, pin) in chain.indexed)
          if (allowed.contains(pin.key) ||
              (!secure &&
                  !priorPins.contains(pin.key) &&
                  !advertised.contains(pin.key)))
            i,
    ];
    return {
      'previous': previous?.toJson(),
      'expected_generation': view.generation,
      'make_default': makeDefault,
      'resume': resume,
      'policy': classic
          ? null
          : {
              ...?prior,
              'id': id,
              'quality_failover':
                  shared || prior == null || prior['quality_failover'] == true,
              'tiers': tiers,
              'wire': wire,
              'min_wire': minimum,
              'legacy_baseline': baseline,
            },
    };
  }
}

/// Separate adjacent owners within a priority. Never merge unrelated
/// catalogue rows merely because they resolve to the same IP address.
List<List<NodeTarget>> nodeRuns(List<NodeTarget> pins) {
  final result = <List<NodeTarget>>[];
  for (final pin in pins) {
    final last = result.lastOrNull?.last;
    if (last == null ||
        last.nodeId != pin.nodeId ||
        last.endpoint.host != pin.endpoint.host) {
      result.add([]);
    }
    result.last.add(pin);
  }
  return result;
}
