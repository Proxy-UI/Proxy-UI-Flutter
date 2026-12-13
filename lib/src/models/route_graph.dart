import 'upstream_endpoint.dart';
import 'website_rule.dart';

/// The persisted order is the user's priority. The runtime never reorders it.
class RouteGraph {
  const RouteGraph({
    required this.id,
    required this.name,
    required this.chain,
    required this.timeoutMs,
  });

  factory RouteGraph.fromJson(Map json) => RouteGraph(
    id: json['id'] as String,
    name: json['name'] as String,
    chain: [
      for (final node in json['chain'] as List) NodeTarget.fromPin(node as Map),
    ],
    timeoutMs: json['connect_timeout_ms'] as int,
  );

  final String id;
  final String name;
  final List<NodeTarget> chain;
  final int timeoutMs;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'connect_timeout_ms': timeoutMs,
    'chain': [for (final node in chain) node.toPin()],
  };

  String get summary => chain.map((h) => h.displayName).join(' → ');
}

enum ProbeMode { native, carrier }

class ProbePolicy {
  const ProbePolicy({
    this.enabled = true,
    this.mode = ProbeMode.native,
    this.interval = 30,
    this.recheck = 10,
    this.jitter = 3,
    this.concurrency = 4,
    this.grace = 300,
  });

  factory ProbePolicy.fromJson(Map json) => ProbePolicy(
    enabled: json['enabled'] as bool,
    mode: ProbeMode.values.byName(json['mode'] as String? ?? 'native'),
    interval: json['interval_s'] as int,
    recheck: json['recheck_s'] as int,
    jitter: json['jitter_s'] as int,
    concurrency: json['max_concurrency'] as int,
    grace: json['idle_grace_s'] as int,
  );

  final bool enabled;
  final ProbeMode mode;
  final int interval;
  final int recheck;
  final int jitter;
  final int concurrency;
  final int grace;

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'mode': mode.name,
    'interval_s': interval,
    'recheck_s': recheck,
    'jitter_s': jitter,
    'max_concurrency': concurrency,
    'idle_grace_s': grace,
  };
}

enum Reachability { unknown, reachable, unreachable }

class RouteHealth {
  RouteHealth.fromJson(Map json)
    : node = NodeTarget.fromPin(json),
      state = Reachability.values.byName(json['state'] as String),
      timedOut = json['outcome'] == 'timeout',
      latencyMs = json['latency_ms'] as int?,
      checkedAgo = json['checked_ago_ms'] as int?,
      expiresIn = json['expires_in_ms'] as int?,
      nextIn = json['next_in_ms'] as int?,
      queued = json['queued'] == true,
      probing = json['probing'] == true;

  final NodeTarget node;
  final Reachability state;
  final bool timedOut;
  final int? latencyMs;
  final int? checkedAgo;
  final int? expiresIn;
  final int? nextIn;
  final bool queued;
  final bool probing;
}

class GraphActivity {
  GraphActivity.fromJson(Map json)
    : active = json['active'] == true,
      connections = json['connections'] as int;
  final bool active;
  final int connections;
}

class ProbeEvent {
  ProbeEvent.fromJson(Map json)
    : at = DateTime.fromMillisecondsSinceEpoch(json['at_ms'] as int),
      node = NodeTarget.fromPin(json),
      graphId = json['graph_id'] as String?,
      source = json['source'] as String,
      outcome = json['outcome'] as String,
      latencyMs = json['latency_ms'] as int,
      recovered = json['recovered'] == true;

  final DateTime at;
  final NodeTarget node;
  final String? graphId;
  final String source;
  final String outcome;
  final int latencyMs;
  final bool recovered;
}

class RoutePreview {
  RoutePreview.fromJson(Map json)
    : host = json['host'] as String,
      port = json['port'] as int,
      rule = json['matched_rule'] as String?,
      target = json['target'] is Map
          ? RuleTarget.fromJson(json['target'] as Map)
          : null,
      chosen = json['chosen'] is Map
          ? NodeTarget.fromPin(json['chosen'] as Map)
          : null,
      skipped = [
        for (final node in json['skipped'] as List)
          NodeTarget.fromPin(node as Map),
      ],
      protected = json['protected'] == true,
      useUpstream = json['use_upstream'] == true,
      exhausted = json['exhausted'] == true;

  final String host;
  final int port;
  final String? rule;
  final RuleTarget? target;
  final NodeTarget? chosen;
  final List<NodeTarget> skipped;
  final bool protected;
  final bool useUpstream;
  final bool exhausted;
}

typedef RouteKey = (String, String, int, UpstreamTransport);

class RouteStatus {
  const RouteStatus({
    this.running = false,
    this.graphs = const {},
    this.nodes = const {},
    this.events = const [],
  });

  factory RouteStatus.fromJson(Map data, List events) {
    final nodes = [
      for (final row in data['nodes'] as List) RouteHealth.fromJson(row as Map),
    ];
    return RouteStatus(
      running: data['running'] == true,
      graphs: {
        for (final row in data['graphs'] as List)
          (row as Map)['graph_id'] as String: GraphActivity.fromJson(row),
      },
      nodes: {for (final node in nodes) node.node.key: node},
      events: [for (final row in events) ProbeEvent.fromJson(row as Map)],
    );
  }

  final bool running;
  final Map<String, GraphActivity> graphs;
  final Map<RouteKey, RouteHealth> nodes;
  final List<ProbeEvent> events;

  bool active(String id) => graphs[id]?.active ?? false;
  RouteHealth? health(NodeTarget node) => nodes[node.key];
  int next(RouteGraph graph) => graph.chain.indexWhere(
    (node) => health(node)?.state != Reachability.unreachable,
  );
}
