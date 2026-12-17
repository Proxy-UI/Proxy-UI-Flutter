import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:proxy_ui/src/ffi/native_proxy_operations.dart';
import 'package:proxy_ui/src/models/adaptive_access.dart';
import 'package:proxy_ui/src/models/graph_draft.dart';
import 'package:proxy_ui/src/models/route_graph.dart';
import 'package:proxy_ui/src/models/upstream_endpoint.dart';
import 'package:proxy_ui/src/models/website_rule.dart';
import 'package:proxy_ui/src/services/adaptive_access.dart';

import 'support/fake_proxy_service.dart';

const tcp = NodeTarget(
  'a',
  UpstreamEndpoint('edge.example', 1081, UpstreamTransport.tcp),
);
const quic = NodeTarget(
  'a',
  UpstreamEndpoint('edge.example', 1081, UpstreamTransport.quic),
);

AccessMap candidate(NodeTarget pin, {bool reachable = true}) => {
  'hop': pin.toPin(),
  'wire': 'v3',
  'tier': 0,
  'reachable': reachable,
  'failures': 0,
  'distinct_targets': 0,
};

AccessMap state(int generation) => {
  'generation': generation,
  'running': true,
  'policy': {
    'version': 1,
    'future': 2,
    'upstream': {'node_id': 'a', 'mode': 'auto'},
    'graphs': [
      {'id': 'g', 'quality_failover': true, 'min_wire': 'v3'},
    ],
  },
  'locked_nodes': ['a', 'b'],
  'selections': [
    {
      'service': 'tcp',
      'reason': 'higher_version',
      'bound': true,
      'selected': 0,
      'candidates': [
        candidate(tcp),
        candidate(quic),
        candidate(NodeTarget('b', tcp.endpoint)),
        candidate(
          const NodeTarget(
            'a',
            UpstreamEndpoint('other.example', 1082, UpstreamTransport.quic),
          ),
        ),
        candidate(
          const NodeTarget(
            'a',
            UpstreamEndpoint('edge.example', 1082, UpstreamTransport.tcp),
          ),
          reachable: false,
        ),
      ],
    },
    {
      'graph_id': 'g',
      'service': 'tcp',
      'reason': 'alternative_isolated',
      'bound': true,
      'selected': 1,
      'candidates': [candidate(quic), candidate(tcp)],
    },
  ],
};

class _Native extends FakeProxyService {
  final pending = Completer<Map<String, dynamic>>();
  bool legacy = false;

  @override
  Future<Map<String, dynamic>> accessOperation(
    String operation, [
    Map<String, Object?> arguments = const {},
  ]) async {
    if (legacy) throw NativeOperationRejected(operation);
    if (operation == 'access_status_v1') return pending.future;
    expect(operation, 'access_apply_v1');
    return {'Ok': state(2)};
  }
}

void main() {
  test('catalogue edits preserve unrelated pins and grants by socket', () {
    final snapshot = state(11);
    final policy = snapshot['policy'] as Map;
    policy['auto_nodes'] = [
      {
        'node_id': 'edge',
        'mode': 'auto',
        'min_wire': 'legacy',
        'legacy_baseline': [0],
        'endpoints': [
          for (final pin in [tcp, quic]) pin.toPin()..remove('node_id'),
        ],
        'pinned_endpoint': 0,
      },
      {
        'node_id': 'protected',
        'mode': 'auto',
        'min_wire': 'v3',
        'endpoints': [
          {'host': 'other.example', 'port': 1081, 'transport': 'tcp'},
        ],
      },
    ];
    final view = AccessSnapshot.fromJson(snapshot);
    final update = view.selectNode(
      'edge',
      [tcp.endpoint, quic.endpoint],
      quic.endpoint,
      automatic: true,
    )!;
    final next = update['policy'] as Map;
    final entries = next['auto_nodes'] as List;
    expect(next['upstream'], policy['upstream']);
    expect(next['graphs'], policy['graphs']);
    expect(next['future'], 2);
    expect(entries.first, (policy['auto_nodes'] as List)[1]);
    expect(entries.last['pinned_endpoint'], isNull);
    expect(entries.last['legacy_baseline'], [1]);
    expect(update['reset_minimum'], isNull);
    expect(update['expected_generation'], 11);
    expect(
      view.selectNode(
        'edge',
        [tcp.endpoint, quic.endpoint],
        tcp.endpoint,
        automatic: false,
      ),
      isNull,
    );
  });

  test(
    'a graph edit moves grants with exact pins and preserves old chains',
    () {
      const graph = RouteGraph(
        id: 'g',
        name: 'Home',
        chain: [quic, tcp],
        timeoutMs: 2000,
      );
      final empty = AccessSnapshot.fromJson({
        'generation': 0,
        'selections': [],
        'policy': {'version': 1},
      });
      final classic = GraphDraft(
        previous: graph,
        snapshot: empty,
        secure: false,
      )..move(1, 0);
      expect(classic.edit('g', makeDefault: false)['policy'], isNull);

      final raw = state(3);
      final prior = ((raw['policy'] as Map)['graphs'] as List).single as Map;
      prior.addAll(<String, Object>{
        'wire': 'auto',
        'min_wire': 'legacy',
        'legacy_baseline': [0],
      });
      final snapshot = AccessSnapshot.fromJson(raw);
      final draft = GraphDraft(
        previous: graph,
        snapshot: snapshot,
        secure: false,
      );
      expect(draft.rows.length, 1);
      draft.promote(tcp);
      final edit = draft.edit('g', makeDefault: true, resume: true);
      expect(draft.pins.map((p) => p.key), [tcp.key, quic.key]);
      expect((edit['policy'] as Map)['tiers'], isEmpty);
      expect((edit['policy'] as Map)['legacy_baseline'], [1]);
      expect(edit['expected_generation'], 3);
      expect(edit.containsKey('reset_minimum'), isFalse);

      final secure = GraphDraft(
        previous: null,
        snapshot: snapshot,
        secure: true,
        first: tcp,
      );
      final newPolicy =
          secure.edit('secure', makeDefault: false)['policy'] as Map;
      expect(newPolicy['min_wire'], 'v3');
      expect(newPolicy['legacy_baseline'], isEmpty);
    },
  );

  test(
    'manual connection keeps automatic addresses and their original indices',
    () {
      final settings = {
        'node_id': 'a',
        'mode': 'auto',
        'wire': 'auto',
        'min_wire': 'v3',
        'endpoints': [
          for (final pin in [tcp, quic]) pin.toPin()..remove('node_id'),
        ],
        'allow_advertised_ports': true,
      };
      final snapshot = AccessSnapshot.fromJson({
        'generation': 4,
        'selections': [],
        'policy': {'version': 1, 'upstream': settings},
      });
      final edit = snapshot.pinUpstream(1);
      expect((edit['policy'] as Map)['upstream'], {
        ...settings,
        'pinned_endpoint': 1,
      });
      final path = {
        ...candidate(quic),
        'service_unavailable': true,
        'wire': null,
        'control_wire': 'v3',
      };
      AccessSnapshot read() => AccessSnapshot.fromJson({
        'generation': 5,
        'running': true,
        'policy': edit['policy'],
        'selections': [
          {
            'service': 'tcp',
            'reason': 'no_candidate',
            'bound': true,
            'candidates': [path],
          },
        ],
      });
      final pinned = read();
      expect((pinned.pinUpstream(null)['policy'] as Map)['upstream'], settings);
      final updated = pinned.repair(null, [tcp, quic]);
      expect((updated['policy'] as Map)['upstream']['legacy_baseline'], [1]);
      for (final blocked in [
        'identity_failure',
        'legacy_locked',
        'advertised',
        'v3_supported',
      ]) {
        path[blocked] = true;
        expect(read().repairable(null), isEmpty);
        path.remove(blocked);
      }
      path['service_unavailable'] = false;
      path['reachable'] = null;
      expect(read().repairable(null), isEmpty);
      path['reachable'] = false;
      expect(read().repairable(null).single.key, quic.key);
      expect(read().selection(null)!.candidates.single.v3Supported, isNull);
    },
  );

  test('only verified alternatives of the same exact pin may be inserted', () {
    final snapshot = AccessSnapshot.fromJson(state(1));
    final live = AccessSnapshot.fromJson({
      ...state(1),
      'fixed_streams': [
        {
          'endpoint': quic.toPin()..remove('node_id'),
          'active': {'v3': 0, 'legacy': 1},
        },
      ],
    });
    expect(live.sameChoices(snapshot), isFalse);
    expect(live.openWires(tcp.endpoint), isEmpty);
    expect(live.openWires(quic.endpoint), 'legacy ×1');
    final path = AccessPath.fromJson({
      ...candidate(quic),
      'active': {'v3': 1, 'legacy': 0},
    });
    expect(live.openWires(quic.endpoint, path), 'v3 ×1 · legacy ×1');
    final expanded = snapshot.withVerifiedPaths([tcp]);
    expect(snapshot.ordinary(tcp.endpoint)?.choice?.pin.key, tcp.key);
    expect(snapshot.ordinary(quic.endpoint), isNull);
    expect(expanded.map((pin) => pin.key), [tcp.key, quic.key]);
    expect(snapshot.withVerifiedPaths(expanded).length, 2);
    const alternateId = NodeTarget(
      'another',
      UpstreamEndpoint('EDGE.example.', 1081, UpstreamTransport.quic),
    );
    expect(snapshot.withVerifiedPaths([tcp, alternateId]), [tcp, alternateId]);
    expect(
      () => snapshot.selection(null)!.candidates.clear(),
      throwsUnsupportedError,
    );
    expect(() => snapshot.settings('g')!.clear(), throwsUnsupportedError);
    const unrelated = NodeTarget(
      'a',
      UpstreamEndpoint('edge.example', 1080, UpstreamTransport.tcp),
    );
    expect(snapshot.withVerifiedPaths([unrelated]), [unrelated]);
    final seven = [
      tcp,
      for (var i = 1; i < 7; i++) NodeTarget('node$i', tcp.endpoint),
    ];
    final full = snapshot.withVerifiedPaths(seven);
    expect(full, hasLength(8));
    expect(snapshot.withVerifiedPaths(full), same(full));
  });

  test(
    'editing uses the reviewed order and resets only selected identities',
    () {
      final snapshot = AccessSnapshot.fromJson(state(1));
      const original = RouteGraph(
        id: 'g',
        name: 'G',
        chain: [quic, tcp],
        timeoutMs: 2000,
      );
      const reordered = RouteGraph(
        id: 'g',
        name: 'G',
        chain: [tcp, quic],
        timeoutMs: 2000,
      );
      expect(snapshot.next(original, const RouteStatus()), 1);
      expect(snapshot.next(reordered, const RouteStatus()), -1);
      expect(snapshot.grouped(original)?.tiers.single.length, 2);
      expect(snapshot.grouped(reordered), isNull);
      final edited = snapshot.edit(
        graphId: 'g',
        settings: {
          ...snapshot.settings('g')!,
          'tiers': [
            [0, 1],
          ],
        },
      );
      final second = AccessSnapshot.fromJson({
        ...state(1),
        'policy': snapshot.edit(graphId: 'other', settings: {'id': 'other'}),
      });
      final retained = second.edit(graphId: 'g', settings: {'id': 'g'});
      expect((retained['graphs'] as List).map((g) => g['id']), ['g', 'other']);
      expect(second.edit(graphId: 'g', settings: null)['graphs'], [
        {'id': 'other'},
      ]);
      expect(edited['future'], 2);
      expect(edited['upstream'], snapshot.policy['upstream']);
      expect((edited['graphs'] as List).single['min_wire'], 'v3');
      expect(snapshot.update(edited)['expected_chains'], [
        original.toJson()['chain'],
      ]);
      expect(snapshot.update(edited, reviewed: reordered, reset: ['b']), {
        'expected_generation': 1,
        'policy': edited,
        'expected_chains': [reordered.toJson()['chain']],
        'reset_minimum': ['b'],
      });
    },
  );

  test(
    'an old poll cannot overwrite an edit and an older library is detected',
    () async {
      final native = _Native();
      final access = AdaptiveAccess(native);
      addTearDown(access.dispose);
      final old = access.read();
      expect(await access.apply({}), isNull);
      native.pending.complete({'Ok': state(1)});
      await old;
      expect(access.snapshot?.generation, 2);
      native.legacy = true;
      await access.read();
      expect(access.snapshot, isNull);
      expect(access.loadError, AccessFailure.unsupported);
      const original = RouteGraph(
        id: 'g',
        name: 'G',
        chain: [quic, tcp],
        timeoutMs: 2000,
      );
      expect(access.next(original, const RouteStatus()), isNull);
      expect(access.nextPin(original, listenerRunning: true), isNull);
      await access.read();
      expect(access.next(original, const RouteStatus()), isNull);
      expect(await access.refreshNode('a'), AccessFailure.unsupported);
      expect(access.busy, isFalse);
      native.legacy = false;
      expect(await access.apply({}), isNull);
      expect(access.next(original, const RouteStatus()), 1);
      expect(access.nextPin(original, listenerRunning: true)?.key, tcp.key);
      expect(access.nextPin(original, listenerRunning: false), isNull);
    },
  );
}
