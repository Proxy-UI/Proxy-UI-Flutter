import 'route_graph.dart';
import 'website_rule.dart';

/// A successful selection is counted once, regardless of the stream's size.
typedef RouteCounts = ({int routes, int open});
const noRoutes = (routes: 0, open: 0);
typedef FlowKey = (String, RouteKey);

extension RouteCountsSum on RouteCounts {
  RouteCounts operator +(RouteCounts other) =>
      (routes: routes + other.routes, open: open + other.open);
}

/// Sparse, keyed by the graph *and* the entire pin. Two graphs can share
/// health for an endpoint without sharing its traffic.
Map<FlowKey, RouteCounts> parseFlows(List rows) {
  final result = <FlowKey, RouteCounts>{};
  for (final row in rows.cast<Map>()) {
    final id = row['graph_id'] as String;
    for (final pin in (row['flows'] as List).cast<Map>()) {
      final counts = (
        routes: pin['routes_60s'] as int,
        open: pin['active_connections'] as int,
      );
      if (counts != noRoutes) {
        result[(id, NodeTarget.fromPin(pin).key)] = counts;
      }
    }
  }
  return result;
}

class GraphTraffic {
  GraphTraffic(
    this.graph,
    this.index,
    this.isDefault,
    this.sites,
    Map<FlowKey, RouteCounts> flows,
  ) : counts = flows.isEmpty
          ? const {}
          : {
              for (final pin in graph.chain)
                pin.key: ?flows[(graph.id, pin.key)],
            };

  final RouteGraph graph;
  final int index;
  final bool isDefault;
  final List<String> sites;
  final Map<RouteKey, RouteCounts> counts;
  late final RouteCounts total = counts.values.fold(noRoutes, (a, b) => a + b);

  bool get hasTraffic => total != noRoutes;
  bool get assigned => isDefault || sites.isNotEmpty;
  RouteCounts at(NodeTarget pin) => counts[pin.key] ?? noRoutes;
}

class RouteTraffic {
  const RouteTraffic({
    this.graphs = const [],
    this.running = false,
    this.available = false,
  });

  factory RouteTraffic.project(
    List<RouteGraph> graphs,
    String? defaultId,
    List<WebsiteRule> rules,
    Map<FlowKey, RouteCounts>? flows, {
    required bool running,
  }) {
    final sites = <String, List<String>>{};
    for (final rule in rules) {
      if (rule.target case GraphTarget(:final id)) {
        (sites[id] ??= []).add(rule.site);
      }
    }
    return RouteTraffic(
      running: running,
      available: flows != null,
      graphs: [
        for (final (index, graph) in graphs.indexed)
          GraphTraffic(
            graph,
            index,
            graph.id == defaultId,
            sites[graph.id] ?? const [],
            flows ?? const {},
          ),
      ],
    );
  }

  final List<GraphTraffic> graphs;
  final bool running;
  final bool available;
  GraphTraffic? find(String? id) =>
      graphs.where((g) => g.graph.id == id).firstOrNull;
  GraphTraffic? get primary => graphs.where((g) => g.isDefault).firstOrNull;
  bool get hasRoutes => graphs.any((g) => g.assigned || g.hasTraffic);
  bool get hasTraffic => graphs.any((g) => g.hasTraffic);
  RouteCounts get total => graphs.fold(noRoutes, (a, g) => a + g.total);
}
