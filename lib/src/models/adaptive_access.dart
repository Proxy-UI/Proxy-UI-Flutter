import 'route_graph.dart';
import 'route_traffic.dart';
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

enum ForwardingCheck {
  pending,
  confirmed,
  noReply,
  noExit;

  static ForwardingCheck? parse(Object? value) => switch (value) {
    'pending' => pending,
    'confirmed' => confirmed,
    'no_reply' => noReply,
    'no_exit' => noExit,
    _ => null,
  };
}

class AccessPath {
  AccessPath.fromJson(Map json)
    : pin = NodeTarget.fromPin(json['hop'] as Map),
      wire = json['wire'] as String?,
      activeV3 = json['active']?['v3'] as int? ?? 0,
      activeLegacy = json['active']?['legacy'] as int? ?? 0,
      controlWire = json['control_wire'] as String?,
      v3Supported = json['v3_supported'] as bool?,
      forwardingCheck = ForwardingCheck.parse(json['forwarding_check']),
      legacyLocked = json['legacy_locked'] == true,
      serviceUnavailable = json['service_unavailable'] == true,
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
  final int activeV3, activeLegacy;
  int get active => activeV3 + activeLegacy;
  final String? wire, controlWire;
  final bool? reachable, v3Supported;
  final ForwardingCheck? forwardingCheck;
  final bool serviceUnavailable, legacyLocked;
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

  AccessPath? get busiest {
    AccessPath? winner;
    for (final path in candidates) {
      if (path.active > (winner?.active ?? 0)) winner = path;
    }
    return winner;
  }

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
    for (final row in json['fixed_streams'] as List? ?? const []) {
      final endpoint = row['endpoint'] as Map;
      final active = row['active'] as Map;
      _fixed[(
        endpoint['host'] as String,
        endpoint['port'] as int,
        UpstreamTransport.values.byName(endpoint['transport'] as String),
      )] = (
        v3: active['v3'] as int,
        legacy: active['legacy'] as int,
      );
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
  final _fixed = <(String, int, UpstreamTransport), ({int v3, int legacy})>{};

  /// A still-open fixed stream can coexist with an automatic selection
  /// after switching. Never infer an open stream from a saved preference.
  String openWires(UpstreamEndpoint? endpoint, [AccessPath? path]) {
    if (!running || endpoint == null) return '';
    final fixed = _fixed[(endpoint.host, endpoint.port, endpoint.transport)];
    final match = path != null && sameSocket(path.pin.endpoint, endpoint);
    return wireCounts(
      (fixed?.v3 ?? 0) + (match ? path.activeV3 : 0),
      (fixed?.legacy ?? 0) + (match ? path.activeLegacy : 0),
    );
  }

  final _byGraph = <String?, Map<String, AccessSelection>>{};

  Iterable<AccessSelection> decisions(String? graphId) =>
      _byGraph[graphId]?.values ?? const [];

  AccessSelection? selection(String? graphId, [String service = 'tcp']) =>
      _byGraph[graphId]?[service];

  /// A policy generation binds the complete ordered pins and their tiers.
  /// Forwarding observations can still change the winner within that generation.
  bool sameChoices(AccessSnapshot? previous) {
    if (previous == null ||
        previous.graphs.length != graphs.length ||
        previous._fixed.length != _fixed.length ||
        _fixed.entries.any((e) => previous._fixed[e.key] != e.value)) {
      return false;
    }
    bool unchanged(String? id) {
      final a = selection(id);
      final b = previous.selection(id);
      if (a != null && b != null) {
        if (a.candidates.length != b.candidates.length) return false;
        for (final (i, path) in a.candidates.indexed) {
          final old = b.candidates[i];
          if (path.pin.key != old.pin.key ||
              path.activeV3 != old.activeV3 ||
              path.activeLegacy != old.activeLegacy ||
              path.v3Supported != old.v3Supported ||
              path.forwardingCheck != old.forwardingCheck ||
              path.wire != old.wire ||
              path.legacyLocked != old.legacyLocked ||
              path.serviceUnavailable != old.serviceUnavailable) {
            return false;
          }
        }
      }
      return a?.bound == b?.bound &&
          a?.selected == b?.selected &&
          a?.reason == b?.reason &&
          a?.choice?.wire == b?.choice?.wire &&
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
        view == null ||
        !view.bound ||
        first == null ||
        anchor == null ||
        !sameSocket(first.endpoint, anchor)) {
      return null;
    }
    final saved = settings(null);
    if (saved == null) {
      // A typed server address has one runtime-only candidate. Show the
      // actual protocol without inventing an editable upstream profile.
      return supportsAutoNodes && view.candidates.length == 1 ? view : null;
    }
    return saved['mode'] == 'auto' && first.nodeId == saved['node_id']
        ? view
        : null;
  }

  late final List<AccessMap> graphs = List.unmodifiable([
    for (final g in policy['graphs'] as List? ?? const [])
      AccessMap.unmodifiable(g as Map),
  ]);
  late final _byId = {for (final g in graphs) g['id'] as String: g};
  late final AccessMap? upstream = switch (policy['upstream']) {
    final Map value => AccessMap.unmodifiable(value),
    _ => null,
  };
  bool get supportsAutoNodes => policy['auto_nodes'] is List;
  late final Map<String, AccessMap> autoNodes = {
    for (final node in policy['auto_nodes'] as List? ?? const [])
      node['node_id'] as String: AccessMap.unmodifiable(node as Map),
  };

  AccessMap? settings(String? id) {
    if (id != null) return _byId[id];
    final active = selection(null)?.candidates.firstOrNull?.pin.nodeId;
    return autoNodes[active] ?? upstream;
  }

  /// A manually configured upstream owns its exact addresses. A different
  /// catalogue selection must never overwrite those settings.
  AccessMap? nodeProfile(String id) =>
      upstream?['node_id'] == id ? upstream : autoNodes[id];

  static List<NodeTarget> endpoints(AccessMap? profile) {
    if (profile == null) return const [];
    return [
      for (final ep in profile['endpoints'] as List? ?? const [])
        NodeTarget.fromPin({...ep as Map, 'node_id': profile['node_id']}),
    ];
  }

  /// Register a catalogue choice before it becomes the running endpoint.
  /// Keep the exact socket indices and the minimum from every previous pin.
  AccessMap? selectNode(
    String id,
    List<UpstreamEndpoint> known,
    UpstreamEndpoint anchor, {
    required bool automatic,
  }) {
    if (known.isEmpty) return null;
    if (upstream case final profile? when profile['node_id'] == id) {
      if (profile['mode'] != 'auto') return null;
      final index = automatic
          ? null
          : endpoints(profile)
                .indexWhere((p) => sameSocket(p.endpoint, anchor));
      if (index == -1 || profile['pinned_endpoint'] == index) return null;
      final pinned = {...profile}..remove('pinned_endpoint');
      if (index != null) pinned['pinned_endpoint'] = index;
      return update({...policy, 'upstream': pinned});
    }
    if (!supportsAutoNodes) return null;
    final previous = autoNodes[id];
    final old = endpoints(previous);
    final next = [
      if (automatic) anchor,
      for (final ep in known)
        if (!automatic || !sameSocket(ep, anchor)) ep,
    ];
    final pin = automatic
        ? null
        : next.indexWhere((ep) => sameSocket(ep, anchor));
    if (pin == -1) throw ArgumentError('Unknown node endpoint');
    if (previous != null &&
        previous['pinned_endpoint'] == pin &&
        old.length == next.length &&
        old.indexed.every((p) => sameSocket(p.$2.endpoint, next[p.$1]))) {
      return null;
    }
    final baseline = (previous?['legacy_baseline'] as List? ?? const [])
        .cast<int>();
    final minimum = previous?['min_wire'] ?? 'legacy';
    final settings = <String, Object?>{
      'node_id': id,
      'mode': 'auto',
      'wire': 'auto',
      'min_wire': minimum,
      'setup_budget_ms': previous?['setup_budget_ms'] ?? 3000,
      'pinned_endpoint': ?pin,
      'endpoints': [
        for (final ep in next) NodeTarget(id, ep).toPin()..remove('node_id'),
      ],
      'legacy_baseline': [
        if (minimum == 'legacy')
          for (final (i, ep) in next.indexed)
            if (old.indexWhere((p) => sameSocket(p.endpoint, ep)) case final j
                when j < 0 || baseline.contains(j))
              i,
      ],
    };
    return update(_replaceNode(id, settings));
  }

  AccessMap _replaceNode(String id, AccessMap? settings) => {
    ...policy,
    'auto_nodes': [
      for (final entry in autoNodes.entries)
        if (entry.key != id) entry.value,
      ?settings,
    ],
  };

  /// A manual choice narrows just this upstream. Keep every saved address
  /// and its original compatibility index for switching back to automatic.
  late final List<NodeTarget> savedUpstream = _savedUpstream();

  List<NodeTarget> _savedUpstream() {
    final upstream = settings(null);
    if (upstream == null || upstream['mode'] != 'auto') return const [];
    return endpoints(upstream);
  }

  AccessMap pinUpstream(int? index) {
    final upstream = {...settings(null)!}..remove('pinned_endpoint');
    if (index != null) upstream['pinned_endpoint'] = index;
    return update(edit(graphId: null, settings: upstream));
  }

  bool skipsIsolated(String? id) {
    if (id == null) return settings(null)?['mode'] == 'auto';
    return settings(id)?['quality_failover'] == true;
  }

  AccessSelection? grouped(RouteGraph graph) {
    final view = decision(graph);
    if (!skipsIsolated(graph.id) ||
        view == null ||
        !view.tiers.any((tier) => tier.length > 1)) {
      return null;
    }
    return view;
  }

  AccessSelection? decision(RouteGraph graph, [String service = 'tcp']) {
    final view = selection(graph.id, service);
    if (settings(graph.id) == null ||
        view == null ||
        !view.bound ||
        !view.matches(graph) ||
        view.tiers.isEmpty) {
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
    if (graphId == null) {
      final active = this.settings(null)?['node_id'] as String?;
      if (active != null && autoNodes.containsKey(active)) {
        return _replaceNode(active, settings);
      }
      return {...policy, 'upstream': settings};
    }
    return {
      ...policy,
      'graphs': [
        for (final g in graphs)
          if (g['id'] == graphId) ?settings else g,
        if (!_byId.containsKey(graphId)) ?settings,
      ],
    };
  }

  /// The old editor saved an empty compatibility list as "v3 only".
  /// Changing this requires an explicit review of the original local pins.
  /// Never expand to server advertisements or reset persisted version floors.
  List<NodeTarget> repairable(String? graphId) {
    final current = settings(graphId);
    final view = selection(graphId);
    if (view == null ||
        !view.bound ||
        current?['wire'] != 'auto' ||
        current?['min_wire'] != 'v3' ||
        (current?['legacy_baseline'] as List?)?.isNotEmpty == true ||
        view.candidates.any((p) => p.identityFailure)) {
      return const [];
    }
    final pins = view.candidates.where((p) => !p.advertised).toList();
    if (pins.isEmpty) {
      return const [];
    }
    if (graphId == null) {
      final saved = savedUpstream;
      final index = current?['pinned_endpoint'] as int?;
      if (index != null) {
        if (pins.length != 1 ||
            saved.elementAtOrNull(index)?.key != pins.first.pin.key) {
          return const [];
        }
      } else if (saved.length != pins.length ||
          saved.indexed.any((e) => e.$2.key != pins[e.$1].pin.key)) {
        return const [];
      }
    }
    final eligible = pins.where(
      (p) => !p.legacyLocked && p.v3Supported != true,
    );
    if (running &&
        !eligible.any((p) => p.serviceUnavailable || p.reachable == false)) {
      return const [];
    }
    return [for (final path in eligible) path.pin];
  }

  AccessMap repair(String? graphId, List<NodeTarget> approved) {
    final saved = graphId == null
        ? savedUpstream
        : [for (final p in selection(graphId)!.candidates) p.pin];
    final eligible = {for (final pin in repairable(graphId)) pin.key};
    final keys = {
      for (final pin in approved)
        if (eligible.contains(pin.key)) pin.key,
    };
    final baseline = [
      for (final (i, pin) in saved.indexed)
        if (keys.contains(pin.key)) i,
    ];
    if (baseline.isEmpty) throw const FormatException('Empty graph repair');
    final edited = edit(
      graphId: graphId,
      settings: {
        ...settings(graphId)!,
        'min_wire': 'legacy',
        'legacy_baseline': baseline,
      },
    );
    return update(edited);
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
