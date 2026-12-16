import 'route_graph.dart';
import 'upstream_endpoint.dart';
import 'website_rule.dart';

typedef AccessMap = Map<String, Object?>;

bool sameSocket(UpstreamEndpoint a, UpstreamEndpoint b) =>
    a.host == b.host && a.port == b.port && a.transport == b.transport;

(String, int, UpstreamTransport) socketKey(UpstreamEndpoint endpoint) {
  final host = endpoint.host;
  var end = host.length;
  while (end > 0 && host.codeUnitAt(end - 1) == 46) {
    end--;
  }
  return (
    host.substring(0, end).toLowerCase(),
    endpoint.port,
    endpoint.transport,
  );
}

enum ForwardingQuality {
  unknown,
  healthy,
  degraded,
  isolated,
  halfOpen;

  static ForwardingQuality parse(Object? value) => switch (value) {
    'healthy' => healthy,
    'degraded' => degraded,
    'isolated' => isolated,
    'half_open' => halfOpen,
    _ => unknown,
  };
}

class AccessPath {
  AccessPath.fromJson(Map json)
    : pin = NodeTarget.fromPin(json['hop'] as Map),
      wire = json['wire'] as String?,
      controlWire = json['control_wire'] as String?,
      tier = json['tier'] as int,
      reachable = json['reachable'] as bool?,
      identityFailure = json['identity_failure'] == true,
      advertised = json['advertised'] == true,
      quality = ForwardingQuality.parse(json['quality']),
      failures = json['failures'] as int,
      targets = json['distinct_targets'] as int,
      congested = json['congested'] == true,
      lastCheck = json['checked_ago_ms'] as int?,
      retry = json['retry_in_ms'] as int?,
      p90 = json['p90_ms'] as int?;

  bool get verified =>
      reachable == true &&
      !identityFailure &&
      (wire == 'v3' || wire == 'legacy');

  final NodeTarget pin;
  final String? wire, controlWire;
  final bool? reachable;
  final bool identityFailure, advertised, congested;
  final ForwardingQuality quality;
  final int tier, failures, targets;
  final int? lastCheck, retry, p90;
}

class AccessSelection {
  AccessSelection.fromJson(Map json)
    : graphId = json['graph_id'] as String?,
      service = json['service'] as String,
      bound = json['bound'] == true,
      reason = json['reason'] as String,
      selected = json['selected'] as int?,
      candidates = List.unmodifiable([
        for (final row in json['candidates'] as List)
          AccessPath.fromJson(row as Map),
      ]);

  final String? graphId;
  final String service, reason;
  final bool bound;
  final int? selected;
  final List<AccessPath> candidates;

  /// The engine assigns consecutive tiers in pin order. A shared host
  /// does not imply that two paths belong to the same group.
  late final List<List<AccessPath>> tiers = _tiers();

  List<List<AccessPath>> _tiers() {
    final result = <List<AccessPath>>[];
    for (final path in candidates) {
      if (path.tier == result.length) result.add([]);
      if (result.isEmpty || path.tier != result.length - 1) return const [];
      result.last.add(path);
    }
    return List.unmodifiable(result.map(List<AccessPath>.unmodifiable));
  }

  bool matches(RouteGraph graph) =>
      graphId == graph.id && matchesPins(graph.chain);

  bool matchesPins(List<NodeTarget> pins) {
    if (pins.length != candidates.length) return false;
    for (var i = 0; i < pins.length; i++) {
      if (pins[i].key != candidates[i].pin.key) return false;
    }
    return true;
  }

  AccessPath? get choice {
    final index = selected;
    return bound && index != null && index >= 0 && index < candidates.length
        ? candidates[index]
        : null;
  }
}

/// A read-only native decision and the exact policy generation it belongs to.
/// Edits preserve fields belonging to other groups, including future options.
class AccessSnapshot {
  AccessSnapshot.fromJson(Map json)
    : generation = json['generation'] as int,
      running = json['running'] == true,
      policy = AccessMap.unmodifiable(json['policy'] as Map),
      locked = Set<String>.unmodifiable(
        (json['locked_nodes'] as List?)?.cast<String>() ?? const <String>[],
      ),
      selections = List.unmodifiable([
        for (final row in json['selections'] as List)
          AccessSelection.fromJson(row as Map),
      ]) {
    if (policy['version'] != 1) {
      throw const FormatException('Unknown policy version');
    }
    for (final selection in selections) {
      final services = _byGraph[selection.graphId] ??= {};
      if (services.containsKey(selection.service)) {
        throw const FormatException('Duplicate access decision');
      }
      services[selection.service] = selection;
    }
  }

  final int generation;
  final bool running;
  final AccessMap policy;
  final Set<String> locked;
  final List<AccessSelection> selections;

  final _byGraph = <String?, Map<String, AccessSelection>>{};

  Iterable<AccessSelection> decisions(String? graphId) =>
      _byGraph[graphId]?.values ?? const [];

  AccessSelection? selection(String? graphId, [String service = 'tcp']) =>
      _byGraph[graphId]?[service];

  /// A policy generation binds the complete ordered pins and their tiers.
  /// Forwarding observations can still change the winner within that generation.
  bool sameChoices(AccessSnapshot? previous) {
    if (previous == null || previous.graphs.length != graphs.length) {
      return false;
    }
    bool unchanged(String? id) {
      final a = selection(id);
      final b = previous.selection(id);
      return a?.bound == b?.bound &&
          a?.selected == b?.selected &&
          a?.reason == b?.reason &&
          a?.choice?.pin.key == b?.choice?.pin.key &&
          a?.candidates.length == b?.candidates.length;
    }

    return unchanged(null) &&
        graphs.every((graph) => unchanged(graph['id'] as String));
  }

  AccessSelection? ordinary(UpstreamEndpoint? anchor) {
    final view = selection(null);
    final first = view?.candidates.firstOrNull?.pin;
    if (!running ||
        !skipsIsolated(null) ||
        view == null ||
        !view.bound ||
        first == null ||
        anchor == null ||
        first.nodeId != settings(null)?['node_id'] ||
        !sameSocket(first.endpoint, anchor)) {
      return null;
    }
    return view;
  }

  late final List<AccessMap> graphs = List.unmodifiable([
    for (final g in policy['graphs'] as List? ?? const [])
      AccessMap.unmodifiable(g as Map),
  ]);
  late final _byId = {
    for (final g in graphs) g['id'] as String: g,
    if (policy['upstream'] case final Map upstream)
      null: AccessMap.unmodifiable(upstream),
  };
  AccessMap? settings(String? id) => _byId[id];

  bool skipsIsolated(String? id) {
    if (id == null) return settings(null)?['mode'] == 'auto';
    return settings(id)?['quality_failover'] == true;
  }

  AccessSelection? grouped(RouteGraph graph) {
    final view = selection(graph.id);
    if (!skipsIsolated(graph.id) ||
        view == null ||
        !view.bound ||
        !view.matches(graph) ||
        !view.tiers.any((tier) => tier.length > 1)) {
      return null;
    }
    return view;
  }

  /// A stale or reordered graph is blocked until its precise pins are reviewed.
  int next(RouteGraph graph, RouteStatus status) {
    final view = selection(graph.id);
    if (settings(graph.id) == null) return status.next(graph);
    if (view == null ||
        !view.bound ||
        !view.matches(graph) ||
        view.choice == null) {
      return -1;
    }
    return view.selected!;
  }

  /// Only a verified, exact pin in this draft can supply more paths. Never
  /// infer node identity from a shared host or change an existing pin.
  List<NodeTarget> withVerifiedPaths(List<NodeTarget> pins) {
    final upstream = selection(null);
    if (!running || upstream == null || !upstream.bound || pins.length >= 8) {
      return pins;
    }
    final available = upstream.candidates.where((p) => p.verified);
    // Routing requires distinct sockets even if two catalogue entries have
    // different IDs. Authorization still requires an exact saved pin below.
    final seen = {for (final p in pins) socketKey(p.endpoint)};
    final expanded = <NodeTarget>[];
    for (final pin in pins) {
      expanded.add(pin);
      if (!available.any((p) => p.pin.key == pin.key)) continue;
      for (final path in available) {
        final p = path.pin;
        if (seen.length < 8 &&
            pin.nodeId == p.nodeId &&
            pin.endpoint.host == p.endpoint.host &&
            seen.add(socketKey(p.endpoint))) {
          expanded.add(p);
        }
      }
    }
    return expanded;
  }

  AccessMap edit({required String? graphId, required AccessMap? settings}) {
    if (graphId == null) return {...policy, 'upstream': settings};
    return {
      ...policy,
      'graphs': [
        for (final g in graphs)
          if (g['id'] == graphId) ?settings else g,
        if (!_byId.containsKey(graphId)) ?settings,
      ],
    };
  }

  AccessMap update(
    AccessMap edited, {
    RouteGraph? reviewed,
    List<String> reset = const [],
  }) => {
    'expected_generation': generation,
    'policy': edited,
    'expected_chains': [
      for (final entry in edited['graphs'] as List? ?? const [])
        if (reviewed != null && entry['id'] == reviewed.id)
          [for (final p in reviewed.chain) p.toPin()]
        else
          [
            for (final c
                in selection(entry['id'] as String)?.candidates ??
                    const <AccessPath>[])
              c.pin.toPin(),
          ],
    ],
    if (reset.isNotEmpty) 'reset_minimum': reset,
  };
}
