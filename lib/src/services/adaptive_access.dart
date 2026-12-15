import 'package:flutter/foundation.dart';

import '../ffi/native_proxy_operations.dart';
import '../ffi/proxy_service.dart';
import '../models/adaptive_access.dart';
import '../models/route_graph.dart';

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

/// Reads never extend native activity. The visible routing page owns polling.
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

  /// A failed poll cannot turn a previously isolated primary into a healthy
  /// prediction just because the independent entry check still has a Pong.
  int? next(RouteGraph graph, RouteStatus status) {
    if (_unconfirmed.contains(graph.id)) return null;
    return snapshot?.next(graph, status) ?? status.next(graph);
  }

  void _publish(AccessSnapshot? next, AccessFailure? error) {
    if (next != null) {
      _unconfirmed = const {};
    } else if (snapshot case final previous?) {
      _unconfirmed = {
        for (final graph in previous.graphs) graph['id'] as String,
      };
    }
    snapshot = next;
    loadError = error;
  }

  Future<void> read() async {
    if (_disposed || _reading || busy) return;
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
      _reading = false;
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
    super.dispose();
  }
}
