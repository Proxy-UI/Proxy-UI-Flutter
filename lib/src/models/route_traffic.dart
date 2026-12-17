import 'route_graph.dart';
import 'website_rule.dart';

/// A successful selection is counted once, regardless of the stream's size.
typedef RouteCounts = ({int routes, int open});
const noRoutes = (routes: 0, open: 0);
typedef FlowKey = (String, RouteKey);
typedef FlowSample = ({RouteCounts counts, bool fresh, int v3, int legacy});
typedef RouteExit = ({GraphTraffic graph, NodeTarget pin, RouteCounts counts});

String wireCounts(int v3, int legacy) =>
    [if (v3 > 0) 'v3 ×$v3', if (legacy > 0) 'legacy ×$legacy'].join(' · ');

/// Open streams come first, even when their start is outside the minute.
/// Equal counts retain the user's chain order.
int compareExits(RouteExit a, RouteExit b) {
  final x = a.counts, y = b.counts;
  if ((x.open > 0) != (y.open > 0)) return x.open > 0 ? -1 : 1;
  if (x.open == 0 && y.open == 0) {
    final fresh = a.graph.flowing(a.pin);
    if (fresh != b.graph.flowing(b.pin)) return fresh ? -1 : 1;
  }
  if (x.routes != y.routes) return y.routes.compareTo(x.routes);
  return y.open.compareTo(x.open);
}

extension RouteCountsSum on RouteCounts {
  RouteCounts operator +(RouteCounts other) =>
      (routes: routes + other.routes, open: open + other.open);
}

/// Sparse, keyed by the graph *and* the entire pin. Two graphs can share
/// health for an endpoint without sharing its traffic.
Map<FlowKey, FlowSample> parseFlows(List rows) {
  final result = <FlowKey, FlowSample>{};
  for (final row in rows.cast<Map>()) {
    final id = row['graph_id'] as String;
    for (final pin in (row['flows'] as List).cast<Map>()) {
      final counts = (
        routes: pin['routes_60s'] as int,
        open: pin['active_connections'] as int,
      );
      if (counts != noRoutes) {
        result[(id, NodeTarget.fromPin(pin).key)] = (
          counts: counts,
          fresh: pin['recent_selection'] == true,
          v3: pin['active_v3'] as int? ?? 0,
          legacy: pin['active_legacy'] as int? ?? 0,
        );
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
    Map<FlowKey, FlowSample> flows,
  ) : _samples = flows.isEmpty
          ? const {}
          : {
              for (final pin in graph.chain)
                pin.key: ?flows[(graph.id, pin.key)],
            };

  final RouteGraph graph;
  final int index;
  final bool isDefault;
  final List<String> sites;
  final Map<RouteKey, FlowSample> _samples;
  late final RouteCounts total = _samples.values.fold(
    noRoutes,
    (a, b) => a + b.counts,
  );

  bool get hasFlow => _samples.values.any((s) => s.fresh || s.counts.open > 0);
  bool flowing(NodeTarget pin) {
    final sample = _samples[pin.key];
    return sample != null && (sample.counts.open > 0 || sample.fresh);
  }

  bool get hasTraffic => total != noRoutes;
  bool get assigned => isDefault || sites.isNotEmpty;
  RouteCounts at(NodeTarget pin) => _samples[pin.key]?.counts ?? noRoutes;

  String activeWires(NodeTarget pin) {
    final sample = _samples[pin.key];
    if (sample == null) return '';
    return wireCounts(sample.v3, sample.legacy);
  }
}

class RouteTraffic {
  const RouteTraffic({
    this.graphs = const [],
    this.running = false,
    this.available = false,
    this.paused = false,
  });

  factory RouteTraffic.project(
    List<RouteGraph> graphs,
    String? defaultId,
    List<WebsiteRule> rules,
    Map<FlowKey, FlowSample>? flows, {
    required bool running,
    bool paused = false,
  }) {
    final sites = <String, List<String>>{};
    for (final rule in rules) {
      if (rule.target case GraphTarget(:final id)) {
        (sites[id] ??= []).add(rule.site);
      }
    }
    return RouteTraffic(
      running: running,
      paused: paused,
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
  final bool paused;
  bool get usesGraphs => !paused && graphs.any((g) => g.assigned);
  GraphTraffic? find(String? id) =>
      graphs.where((g) => g.graph.id == id).firstOrNull;
  GraphTraffic? get primary => graphs.where((g) => g.isDefault).firstOrNull;
  bool get hasRoutes => graphs.any((g) => g.assigned || g.hasTraffic);
  bool get hasTraffic => graphs.any((g) => g.hasTraffic);
  RouteCounts get total => graphs.fold(noRoutes, (a, g) => a + g.total);

  Iterable<RouteExit> get exits sync* {
    for (final graph in graphs) {
      if (!graph.hasTraffic) continue;
      for (final pin in graph.graph.chain) {
        final counts = graph.at(pin);
        if (counts != noRoutes) yield (graph: graph, pin: pin, counts: counts);
      }
    }
  }

  RouteExit? leadingExit({
    GraphTraffic? within,
    bool Function(NodeTarget)? accepts,
  }) {
    RouteExit? first;
    for (final exit in exits) {
      if (within != null && within != exit.graph) continue;
      if (accepts != null && !accepts(exit.pin)) continue;
      if (first == null || compareExits(exit, first) < 0) first = exit;
    }
    return first;
  }
}
