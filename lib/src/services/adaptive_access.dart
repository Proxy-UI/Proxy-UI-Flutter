import 'package:flutter/foundation.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../ffi/native_proxy_operations.dart';
import '../ffi/proxy_service.dart';
import '../models/adaptive_access.dart';
import '../models/route_graph.dart';
import '../models/website_rule.dart';

enum AccessFailure {
  unsupported,
  conflict,
  minimum,
  invalid,
  offline,
  storage;

  static AccessFailure parse(Object? value) => switch (value) {
    'access_conflict' => conflict,
    'wire_minimum' => minimum,
    'invalid_access' || 'unknown_node' => invalid,
    'unavailable' => offline,
    _ => storage,
  };
}

String accessError(AppLocalizations s, AccessFailure error) => switch (error) {
  AccessFailure.unsupported => s.accessUnknown,
  AccessFailure.conflict => s.accessConflict,
  AccessFailure.minimum => s.accessMinimum,
  AccessFailure.invalid => s.accessInvalid,
  AccessFailure.offline => s.routeStartHint,
  AccessFailure.storage => s.websiteStoreError,
};

/// Reads never extend native activity. Only visible route views own polling.
class AdaptiveAccess extends ChangeNotifier {
  AdaptiveAccess(this._service);

  final ProxyService _service;
  AccessSnapshot? snapshot;
  AccessFailure? loadError;
  bool busy = false;
  bool _disposed = false;
  bool _reading = false;
  int _revision = 0;
  Set<String> _unconfirmed = const {};
  final _choices = ValueNotifier<int>(0);

  /// Sample age, counters and probe timing belong in the full details view.
  /// Only changes to a route's displayed choice should redraw the map bar.
  Listenable get choices => _choices;

  bool isUnconfirmed(String graphId) => _unconfirmed.contains(graphId);

  bool needsReview(RouteGraph graph) {
    final view = snapshot;
    if (view?.settings(graph.id) == null) return false;
    final selection = view?.selection(graph.id);
    return selection == null || !selection.bound || !selection.matches(graph);
  }

  /// When traffic is idle an adaptive graph can still prefer a later pin.
  /// Never invent a winner from an expired or mismatched decision.
  NodeTarget? nextPin(RouteGraph graph, {required bool listenerRunning}) {
    if (isUnconfirmed(graph.id)) return null;
    final view = snapshot;
    if (view == null || view.settings(graph.id) == null) {
      return graph.chain.firstOrNull;
    }
    final selection = view.selection(graph.id);
    // Stopping the listener also stops polling. Its last observation may
    // still report a running engine until the next start.
    if (!listenerRunning ||
        !view.running ||
        selection == null ||
        !selection.matches(graph)) {
      return null;
    }
    return selection.choice?.pin;
  }

  /// A failed poll cannot turn a previously isolated primary into a healthy
  /// prediction just because the independent entry check still has a Pong.
  int? next(RouteGraph graph, RouteStatus status) {
    if (_unconfirmed.contains(graph.id)) return null;
    return snapshot?.next(graph, status) ?? status.next(graph);
  }

  void _publish(AccessSnapshot? next, AccessFailure? error) {
    final previous = snapshot;
    if (next != null) {
      _unconfirmed = const {};
    } else if (previous != null) {
      _unconfirmed = {
        for (final graph in previous.graphs) graph['id'] as String,
      };
    }
    snapshot = next;
    loadError = error;
    if (previous?.generation != next?.generation ||
        previous?.running != next?.running ||
        (next != null && !next.sameChoices(previous))) {
      _choices.value++;
    }
  }

  Future<void> read({bool afterEdit = false}) async {
    if (_disposed || busy || (_reading && !afterEdit)) return;
    if (afterEdit) ++_revision;
    _reading = true;
    final revision = _revision;
    AccessFailure? error;
    AccessSnapshot? next;
    try {
      final data = await _service.accessOperation('access_status_v1');
      final value = data['Ok'];
      if (value is Map) {
        next = AccessSnapshot.fromJson(value);
      } else {
        error = AccessFailure.parse(data['Err']);
      }
    } on NativeOperationRejected {
      error = AccessFailure.unsupported;
    } on FormatException {
      error = AccessFailure.unsupported;
    } catch (_) {
      error = AccessFailure.storage;
    } finally {
      if (revision == _revision) _reading = false;
    }
    if (_disposed || revision != _revision) return;
    _publish(next, error);
    notifyListeners();
  }

  Future<AccessFailure?> apply(AccessMap update) =>
      _submit('access_apply_v1', {'update': update});
  Future<AccessFailure?> refreshNode(String node) =>
      _submit('access_refresh_v1', {'node_id': node});

  Future<AccessFailure?> _submit(String op, AccessMap args) async {
    if (_disposed || busy) return AccessFailure.conflict;
    busy = true;
    ++_revision;
    _reading = false;
    notifyListeners();
    try {
      final result = await _service.accessOperation(op, args);
      if (result['Err'] != null) return AccessFailure.parse(result['Err']);
      if (!_disposed && op == 'access_apply_v1') {
        _publish(AccessSnapshot.fromJson(result['Ok'] as Map), null);
      }
      return null;
    } on NativeOperationRejected {
      return AccessFailure.unsupported;
    } catch (_) {
      return AccessFailure.storage;
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _choices.dispose();
    super.dispose();
  }
}
