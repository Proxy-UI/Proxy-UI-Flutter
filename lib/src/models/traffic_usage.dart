import 'package:flutter/foundation.dart';

import 'upstream_endpoint.dart';

/// Only whole calendar dates are represented. UTC arithmetic keeps a local
/// date one day wide even at a daylight saving transition.
String usageDate(DateTime date) => date.toIso8601String().split('T').first;

typedef Volume = ({int upload, int download});
const noUsage = (upload: 0, download: 0);

extension TrafficVolume on Volume {
  int get total => upload + download;
  Volume operator +(Volume other) =>
      (upload: upload + other.upload, download: download + other.download);
}

typedef UsageEndpoint = ({String host, int port, UpstreamTransport carrier});
typedef UsagePin = ({String? id, UsageEndpoint? endpoint});
typedef NodeUsage = Map<UsagePin, Volume>;

extension UsageAddress on UsageEndpoint {
  UpstreamEndpoint get address => UpstreamEndpoint(host, port, carrier);
}

class TrafficUsage {
  const TrafficUsage._(this.today, this.days, this.saveFailed);

  final DateTime today;
  final Map<DateTime, NodeUsage> days;
  final bool saveFailed;

  static const retention = 30;

  static DateTime _date(String value) {
    final date = DateTime.parse('${value}T00:00:00Z');
    if (usageDate(date) != value) throw const FormatException('Invalid date');
    return date;
  }

  /// A same-day refresh replaces today's cumulative counters. Adding them
  /// instead would charge every long-lived connection again on each poll.
  factory TrafficUsage.read(
    Map<String, dynamic> data, {
    TrafficUsage? previous,
  }) {
    final today = _date(data['today'] as String);
    final failed = data['save_failed'] == true;
    final partial = previous != null && today == previous.today;
    final result = partial ? {...previous.days} : <DateTime, NodeUsage>{};
    if (partial) result.remove(today);
    for (final day in data['days'] as List) {
      final date = _date(day['date'] as String);
      final age = today.difference(date).inDays;
      if (age < 0 || age >= retention || (partial && date != today)) continue;
      final nodes = <UsagePin, Volume>{};
      for (final row in day['nodes'] as List) {
        final endpoint = row['endpoint'];
        final UsagePin pin = (
          id: row['node_id'] as String?,
          endpoint: endpoint == null
              ? null
              : (
                  host: (endpoint['host'] as String).toLowerCase(),
                  port: endpoint['port'] as int,
                  carrier: UpstreamTransport.values.byName(
                    endpoint['transport'] as String,
                  ),
                ),
        );
        final volume = (
          upload: row['upload'] as int,
          download: row['download'] as int,
        );
        if (volume.upload < 0 || volume.download < 0) {
          throw const FormatException('Invalid byte count');
        }
        if (volume.total > 0) nodes[pin] = (nodes[pin] ?? noUsage) + volume;
      }
      if (nodes.isNotEmpty) result[date] = nodes;
    }
    if (partial &&
        previous.saveFailed == failed &&
        mapEquals(previous.days[today], result[today])) {
      return previous;
    }
    return TrafficUsage._(today, result, failed);
  }
}

/// One logical node can advertise both TCP and QUIC. An old, unknown pin
/// retains its original name and address when the catalogue changes.
typedef UsageNode = ({String id, String address, String country});
typedef UsagePoint = ({DateTime date, Volume volume});
typedef UsageRanking = List<MapEntry<UsageNode, Volume>>;

class UsageReport {
  UsageReport(
    TrafficUsage history,
    int length,
    UsageNode Function(UsagePin) identify,
  ) {
    final first = history.today.subtract(Duration(days: length - 1));
    final identities = <UsagePin, UsageNode>{};
    for (var i = 0; i < length; i++) {
      final date = first.add(Duration(days: i));
      final day = <UsageNode, Volume>{};
      var sum = noUsage;
      history.days[date]?.forEach((pin, volume) {
        final node = identities.putIfAbsent(pin, () => identify(pin));
        day[node] = (day[node] ?? noUsage) + volume;
        totals[node] = (totals[node] ?? noUsage) + volume;
        sum += volume;
      });
      byDay[date] = day;
      series.add((date: date, volume: sum));
      total += sum;
    }
  }

  final byDay = <DateTime, Map<UsageNode, Volume>>{};
  final totals = <UsageNode, Volume>{};
  final series = <UsagePoint>[];
  Volume total = noUsage;

  List<UsagePoint> seriesFor(UsageNode node) => [
    for (final day in byDay.entries)
      (date: day.key, volume: day.value[node] ?? noUsage),
  ];

  UsageRanking ranking(DateTime? date) {
    final values = date == null ? totals : byDay[date]!;
    return values.entries.toList()..sort((a, b) {
      final order = b.value.total.compareTo(a.value.total);
      if (order != 0) return order;
      final address = a.key.address.compareTo(b.key.address);
      return address != 0 ? address : a.key.id.compareTo(b.key.id);
    });
  }
}
