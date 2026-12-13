import 'package:flutter/widgets.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/country_atlas.dart';
import '../../models/node_model.dart';
import '../../models/route_traffic.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';

/// Carry the exact pin when navigating from a route. Two transports can
/// share one planet, and the same planet can be in several graphs.
class GalaxyLocation {
  const GalaxyLocation(this.id, {this.graphId, this.pin});

  final String id;
  final String? graphId;
  final NodeTarget? pin;
}

/// A refresh replaces the whole catalogue. Index it once when a route view
/// first needs it, but check the current QUIC advertisement for each pin.
final _indices = Expando<Map<String, List<NodeInfo>>>();

bool matchesPin(ProxyState state, NodeInfo item, NodeTarget pin) {
  if (pin.nodeId != item.nodeId) return false;
  final actual = state.endpointOf(item, pin.endpoint.transport);
  return actual != null &&
      actual.port == pin.endpoint.port &&
      actual.host.toLowerCase() == pin.endpoint.host.toLowerCase();
}

NodeInfo? pinNode(ProxyState state, NodeTarget pin) {
  final catalogue = state.nodes;
  final index = _indices[catalogue] ??= _index(catalogue);
  return index[pin.nodeId]?.where((n) => matchesPin(state, n, pin)).firstOrNull;
}

Map<String, List<NodeInfo>> _index(List<NodeInfo> nodes) {
  final result = <String, List<NodeInfo>>{};
  for (final node in nodes) {
    (result[node.nodeId] ??= []).add(node);
  }
  return result;
}

String pinCountry(ProxyState state, NodeInfo? node, NodeTarget pin) {
  if (node == null) return '';
  final check = state.verificationFor(node, pin.endpoint.transport);
  return normalizeCountryCode(
    check != null && check.isVerified && check.countryCode.isNotEmpty
        ? check.countryCode
        : state.effectiveCountry(node),
  );
}

String pinPlace(BuildContext context, String code) => code.isEmpty
    ? context.l10n.galaxyUnlocated
    : countryName(code, Localizations.localeOf(context).languageCode);

String trafficLabel(
  AppLocalizations s,
  RouteTraffic traffic,
  RouteCounts total,
) => !traffic.running
    ? s.routeOffline
    : !traffic.available
    ? s.routeStatsUnavailable
    : total == noRoutes
    ? s.routeWaiting
    : s.routeStats(total.routes, total.open);
