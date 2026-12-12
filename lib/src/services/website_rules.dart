import 'package:flutter/foundation.dart';

import '../ffi/proxy_service.dart';
import '../models/route_graph.dart';
import '../models/website_rule.dart';

enum WebsiteRuleError {
  invalidRule,
  invalidGraph,
  inUse,
  invalidPolicy,
  notRunning,
  storage;

  static WebsiteRuleError fromKind(Object? kind) => switch (kind) {
    'invalid_rule' => invalidRule,
    'invalid_graph' || 'unknown_graph' || 'unknown_node' => invalidGraph,
    'route_in_use' => inUse,
    'invalid_policy' => invalidPolicy,
    'not_running' => notRunning,
    _ => storage,
  };
}

/// UI snapshot of the native profile shared with the local controller.
/// Reading status or previewing a site never marks a graph active.
class WebsiteRules extends ChangeNotifier {
  WebsiteRules(this._service);

  final ProxyService _service;
  List<WebsiteRule> _rules = const [];
  List<RouteGraph> _graphs = const [];
  RouteStatus _status = const RouteStatus();
  ProbePolicy _policy = const ProbePolicy();
  String? _defaultId;
  bool _supportsRouting = false;
  bool _loaded = false;
  bool _busy = false;
  bool _refreshing = false;
  int _revision = 0;
  WebsiteRuleError? _loadError;
  bool _disposed = false;

  List<WebsiteRule> get rules => _rules;
  List<RouteGraph> get graphs => _graphs;
  RouteStatus get status => _status;
  ProbePolicy get policy => _policy;
  String? get defaultId => _defaultId;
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

  Future<WebsiteRuleError?> remove(String site) =>
      _apply({'action': 'remove', 'site': site});

  Future<WebsiteRuleError?> saveGraph(
    RouteGraph graph, {
    required bool makeDefault,
  }) => _apply({
    'action': 'set_graph',
    'graph': graph.toJson(),
    'make_default': makeDefault,
  });

  Future<WebsiteRuleError?> deleteGraph(String id) =>
      _apply({'action': 'delete_graph', 'id': id});

  Future<WebsiteRuleError?> setDefault(String? id) =>
      _apply({'action': 'set_default', 'graph_id': id});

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
    }
    _rules = rules;
    _graphs = graphs;
    _policy = policy;
    _defaultId = defaultId;
    _loaded = true;
    _loadError = null;
    _revision++;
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
    super.dispose();
  }
}
