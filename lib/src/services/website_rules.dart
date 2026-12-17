import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ffi/proxy_service.dart';
import '../models/route_graph.dart';
import '../models/route_traffic.dart';
import '../models/website_rule.dart';

enum WebsiteRuleError {
  invalidRule,
  invalidRuleLimit,
  ruleLimitReached,
  ruleLimitBelowCount,
  invalidGraph,
  graphConflict,
  wireMinimum,
  inUse,
  invalidPolicy,
  notRunning,
  storage;

  static WebsiteRuleError fromKind(Object? kind) => switch (kind) {
    'invalid_rule' => invalidRule,
    'invalid_rule_limit' => invalidRuleLimit,
    'rule_limit_reached' => ruleLimitReached,
    'rule_limit_below_count' => ruleLimitBelowCount,
    'invalid_graph' ||
    'unknown_graph' ||
    'unknown_node' ||
    'invalid_access' => invalidGraph,
    'access_conflict' => graphConflict,
    'wire_minimum' => wireMinimum,
    'route_in_use' => inUse,
    'invalid_policy' => invalidPolicy,
    'not_running' => notRunning,
    _ => storage,
  };
}

/// UI snapshot of the native profile shared with the local controller.
/// Reading status or previewing a site never marks a graph active.
class WebsiteRules extends ChangeNotifier {
  WebsiteRules(this._service, {this._readAccess});

  final ProxyService _service;
  final Future<void> Function()? _readAccess;
  List<WebsiteRule> _rules = const [];
  int? _ruleLimit;
  List<RouteGraph> _graphs = const [];
  RouteStatus _status = const RouteStatus();
  ProbePolicy _policy = const ProbePolicy();
  String? _defaultId;
  bool _graphsPaused = false;
  bool _supportsGraphActions = false;
  bool _supportsGraphEditor = false;
  bool _supportsRouting = false;
  bool _loaded = false;
  bool _busy = false;
  bool _refreshing = false;
  int _revision = 0;
  WebsiteRuleError? _loadError;
  bool _disposed = false;

  final _traffic = ValueNotifier<RouteTraffic>(const RouteTraffic());
  ValueListenable<RouteTraffic> get traffic => _traffic;
  Map<FlowKey, FlowSample>? _flows;
  bool? _canSample;
  bool _running = false;
  int _views = 0;
  Timer? _timer;
  bool _sampling = false;

  /// A dashboard, a map and an open details dialog share one poll. The
  /// listener transition invalidates even a response already in flight.
  void listenerChanged(bool running) {
    if (_disposed || running == _running) return;
    _running = running;
    _flows = null;
    _publishTraffic();
    _syncTimer();
  }

  void watchTraffic() {
    if (_disposed || ++_views != 1) return;
    if (!_loaded || (_graphs.isNotEmpty && _canSample == null)) {
      unawaited(refresh());
    } else {
      _syncTimer();
    }
  }

  void unwatchTraffic() {
    if (_disposed) return;
    --_views;
    _syncTimer();
  }

  bool get _needsTraffic {
    final snapshot = _traffic.value;
    return _canSample == true &&
        snapshot.hasRoutes &&
        (!snapshot.paused || !snapshot.available || snapshot.hasTraffic);
  }

  void _syncTimer({bool sampled = false}) {
    if (!_running ||
        _views == 0 ||
        (!_needsTraffic && (!_supportsRouting || _readAccess == null))) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 1), _sample);
    unawaited(_readAccess?.call());
    if (!sampled) unawaited(_sample(_timer!));
  }

  Future<void> _sample(Timer source) async {
    if (_disposed || source != _timer) return;
    // A slow flow sample must not delay an independent access decision.
    if (source.tick > 0 && source.tick.isEven) unawaited(_readAccess?.call());
    if (_sampling || _refreshing || _busy || !_needsTraffic) return;
    _sampling = true;
    final revision = _revision;
    Map<FlowKey, FlowSample>? next;
    try {
      final result = await _service.websiteRules({'action': 'traffic'});
      if (result['Ok'] case {'graphs': final List rows}) {
        next = parseFlows(rows);
      }
    } catch (_) {
      // Show unavailable instead of keeping old connections alive.
    } finally {
      _sampling = false;
    }
    if (_disposed ||
        source != _timer ||
        revision != _revision ||
        mapEquals(_flows, next)) {
      return;
    }
    _flows = next;
    _publishTraffic();
    // The last stream can outlive removal of the graph's website rule.
    _syncTimer(sampled: true);
    if (!_traffic.value.hasRoutes) _notify();
  }

  void _publishTraffic() {
    _traffic.value = RouteTraffic.project(
      _graphs,
      _defaultId,
      _rules,
      _flows,
      running: _running,
      paused: _graphsPaused,
    );
  }

  List<WebsiteRule> get rules => _rules;
  int? get ruleLimit => _ruleLimit;
  List<RouteGraph> get graphs => _graphs;
  RouteStatus get status => _status;
  ProbePolicy get policy => _policy;
  String? get defaultId => _defaultId;
  bool get graphsPaused => _graphsPaused;
  bool get supportsGraphActions => _supportsGraphActions;
  bool get supportsGraphEditor => _supportsGraphEditor;
  bool get supportsRouting => _supportsRouting;
  bool get isLoaded => _loaded;
  bool get isBusy => _busy;
  WebsiteRuleError? get loadError => _loadError;

  RouteGraph? graph(String? id) => _graphs.where((g) => g.id == id).firstOrNull;

  bool referenced(String id) =>
      id == defaultId ||
      _rules.any(
        (r) => r.target is GraphTarget && (r.target as GraphTarget).id == id,
      );

  Future<void> load() async {
    _loadError = await _apply({'action': 'list'});
    _notify();
  }

  /// A slow refresh must never replace a newer UI or controller edit.
  Future<void> refresh() async {
    if (_disposed || _busy || _refreshing) return;
    _refreshing = true;
    final revision = _revision;
    try {
      final result = await _service.websiteRules({'action': 'list'});
      if (!_disposed &&
          !_busy &&
          _revision == revision &&
          result['Ok'] is Map) {
        replace(result['Ok'] as Map);
      }
    } catch (_) {
      // Keep the last complete snapshot. The next visible refresh retries.
    } finally {
      _refreshing = false;
    }
  }

  Future<WebsiteRuleError?> save(
    String site,
    RuleTarget target, {
    String? previous,
  }) => _apply({
    'action': 'set',
    if (previous != null && previous != site) 'previous': previous,
    'site': site,
    'target': target.toJson(),
  });

  Future<WebsiteRuleError?> setRuleLimit(int limit) =>
      _apply({'action': 'set_rule_limit', 'rule_limit': limit});

  Future<WebsiteRuleError?> remove(String site) =>
      _apply({'action': 'remove', 'site': site});

  Future<WebsiteRuleError?> saveGraph(
    RouteGraph graph, {
    required bool makeDefault,
    Map<String, Object?>? edit,
  }) => _apply({
    'action': edit == null ? 'set_graph' : 'save_graph_v2',
    'graph': graph.toJson(),
    if (edit == null) 'make_default': makeDefault else 'edit': edit,
  });

  Future<WebsiteRuleError?> deleteGraph(String id) =>
      _apply({'action': 'delete_graph', 'id': id});

  Future<WebsiteRuleError?> deleteReviewedGraph(
    RouteGraph graph,
    int generation,
  ) => _apply({
    'action': 'delete_graph_v2',
    'previous': graph.toJson(),
    'expected_generation': generation,
  });

  Future<WebsiteRuleError?> setDefault(String? id) =>
      _apply({'action': 'set_default', 'graph_id': id});

  Future<WebsiteRuleError?> setGraphsPaused(bool paused) =>
      _apply({'action': 'set_graphs_paused', 'paused': paused});

  /// Promote against the latest native snapshot, including intervening
  /// controller edits. A full graph can still reorder an existing pin.
  Future<WebsiteRuleError?> promote(
    String id,
    NodeTarget node, {
    required bool resume,
  }) => _apply({
    'action': 'promote_graph_node',
    'id': id,
    'node': node.toPin(),
    'resume': resume,
  });

  Future<WebsiteRuleError?> setScheduler(ProbePolicy value) =>
      _apply({'action': 'set_scheduler', 'policy': value.toJson()});

  Future<WebsiteRuleError?> toggleScheduler() =>
      _apply({'action': 'set_enabled', 'enabled': !policy.enabled});

  Future<WebsiteRuleError?> probe({String? graphId, NodeTarget? node}) =>
      _apply({
        'action': 'probe',
        'graph_id': ?graphId,
        if (node != null) 'node': node.toPin(),
      });

  Future<RoutePreview> resolve(String input) async {
    final result = await _service.websiteRules({
      'action': 'resolve',
      'site': input,
    });
    if (result['Ok'] case {'preview': final Map preview}) {
      return RoutePreview.fromJson(preview);
    }
    throw WebsiteRuleError.fromKind(result['Err']);
  }

  /// Controller callbacks carry the persisted policy. Listener snapshots
  /// additionally carry health, activity and the recent event log.
  void replace(Map<dynamic, dynamic> json) {
    if (_disposed) return;
    final rules = WebsiteRule.listFromJson(json);
    final graphs = [
      for (final row in json['graphs'] as List? ?? const [])
        RouteGraph.fromJson(row as Map),
    ];
    final policy = json['scheduler'] is Map
        ? ProbePolicy.fromJson(json['scheduler'] as Map)
        : const ProbePolicy();
    final defaultId = json['default_graph'] as String?;
    if (json['status'] case final Map data) {
      _status = RouteStatus.fromJson(data, json['events'] as List? ?? const []);
      _supportsRouting = true;
      _supportsGraphActions = json.containsKey('graphs_paused');
      _supportsGraphEditor = json['graph_editor_version'] == 2;
      final rows = data['graphs'] as List;
      if (rows.isNotEmpty) {
        _canSample = (rows.first as Map).containsKey('flows');
      }
      _flows = _running && _canSample == true ? parseFlows(rows) : null;
    }
    _rules = rules;
    _ruleLimit = json['rule_limit'] as int? ?? _ruleLimit;
    _graphs = graphs;
    _policy = policy;
    _defaultId = defaultId;
    _graphsPaused = json['graphs_paused'] == true;
    _loaded = true;
    _loadError = null;
    _revision++;
    _publishTraffic();
    _syncTimer(sampled: json['status'] is Map);
    if (_views != 0 && _graphs.isNotEmpty && _canSample == null) {
      unawaited(refresh());
    }
    _notify();
  }

  Future<WebsiteRuleError?> _apply(Map<String, Object?> change) async {
    if (_busy || _disposed) return WebsiteRuleError.storage;
    _busy = true;
    final revision = ++_revision;
    bool conflicted = false;
    _notify();
    try {
      final result = await _service.websiteRules(change);
      if (result['Ok'] case final Map rules) {
        conflicted = _revision != revision;
        if (!conflicted) replace(rules);
        return null;
      }
      return WebsiteRuleError.fromKind(result['Err']);
    } catch (_) {
      return WebsiteRuleError.storage;
    } finally {
      _busy = false;
      _notify();
      if (conflicted) await refresh();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _traffic.dispose();
    super.dispose();
  }
}
