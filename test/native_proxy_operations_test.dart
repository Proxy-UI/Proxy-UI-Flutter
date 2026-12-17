import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:proxy_ui/src/ffi/native_proxy_operations.dart';
import 'package:proxy_ui/src/models/adaptive_access.dart';
import 'package:proxy_ui/src/models/graph_draft.dart';
import 'package:proxy_ui/src/models/route_graph.dart';
import 'package:proxy_ui/src/models/upstream_endpoint.dart';

void main() {
  final path = Platform.environment['CIPHERRELAY_NATIVE_TEST_LIB'];
  test(
    'large access snapshots retain their own response through concurrent callbacks',
    () async {
      final ops = NativeProxyOperations(library: DynamicLibrary.open(path!));
      final profile = await Directory.systemTemp.createTemp('access-status-');
      addTearDown(() => profile.delete(recursive: true));
      final origin = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(origin.close);
      final pins = [
        for (var i = 0; i < 8; i++)
          {
            'node_id': 'loop-$i',
            'host': '127.0.0.${i + 1}',
            'port': origin.port,
            'transport': 'tcp',
          },
      ];
      final policies = <AccessMap>[];
      for (var i = 0; i < 14; i++) {
        final graph = {
          'id': 'g$i',
          'name': 'Graph $i',
          'connect_timeout_ms': 1000,
          'chain': pins,
        };
        final result = await ops.run(
          'site_rules',
          arguments: {
            'action': 'set_graph',
            'directory': profile.path,
            'graph': graph,
          },
        );
        expect(result['Err'], isNull);
        policies.add({'id': graph['id'], 'quality_failover': true});
      }
      final edit = {
        'expected_generation': 0,
        'expected_chains': [for (final _ in policies) pins],
        'policy': {'version': 1, 'graphs': policies},
      };
      final arguments = {'directory': profile.path, 'update': edit};
      final applied = await ops.run('access_apply_v1', arguments: arguments);
      expect(jsonEncode(applied).length, greaterThan(65536));
      final results = await Future.wait([
        ops.run('access_status_v1', arguments: {'directory': profile.path}),
        ops.run('access_apply_v1', arguments: arguments),
      ]).timeout(const Duration(seconds: 10));
      final snapshot = AccessSnapshot.fromJson(results.first['Ok'] as Map);
      expect(snapshot.generation, 1);
      expect(snapshot.selections, hasLength(policies.length * 2));
      expect(snapshot.decisions('g13').map((e) => e.service), ['tcp', 'dns']);
      expect(
        snapshot.selection('g13', 'dns')?.candidates.last.pin.toPin(),
        pins.last,
      );
      expect(results.last['Err'], 'access_conflict');

      // A single graph edit, even in a large old profile, must move the
      // selected endpoints and their access binding together.
      final oldGraph = RouteGraph.fromJson({
        'id': 'g13',
        'name': 'Graph 13',
        'chain': pins,
        'connect_timeout_ms': 1000,
      });
      final draft = GraphDraft(
        previous: oldGraph,
        snapshot: snapshot,
        secure: false,
      );
      draft.move(7, 0);
      final reordered = {
        ...oldGraph.toJson(),
        'chain': [for (final pin in draft.pins) pin.toPin()],
      };
      final save = {
        'directory': profile.path,
        'action': 'save_graph_v2',
        'graph': reordered,
        'edit': draft.edit('g13', makeDefault: false),
      };
      final saved = await ops.run('site_rules', arguments: save);
      expect(saved['Err'], isNull);
      expect(saved['Ok']['graph_editor_version'], 2);
      final current = await ops.run(
        'access_status_v1',
        arguments: {'directory': profile.path},
      );
      final read = AccessSnapshot.fromJson(current['Ok'] as Map);
      expect(
        read
            .decision(RouteGraph.fromJson(reordered))
            ?.candidates
            .first
            .pin
            .toPin(),
        pins.last,
      );
      expect(
        (await ops.run('site_rules', arguments: save))['Err'],
        'access_conflict',
      );
      final deleted = await ops.run(
        'site_rules',
        arguments: {
          'directory': profile.path,
          'action': 'delete_graph_v2',
          'previous': reordered,
          'expected_generation': read.generation,
        },
      );
      expect(deleted['Err'], isNull);
      final rest = await ops.run(
        'access_status_v1',
        arguments: {'directory': profile.path},
      );
      final retained = AccessSnapshot.fromJson(rest['Ok'] as Map);
      expect(retained.graphs, hasLength(13));
      final tcp = UpstreamEndpoint(
        '127.0.0.1',
        origin.port,
        UpstreamTransport.tcp,
      );
      final quic = UpstreamEndpoint(
        '127.0.0.1',
        origin.port,
        UpstreamTransport.quic,
      );
      final registered = await ops.run(
        'access_apply_v1',
        arguments: {
          'directory': profile.path,
          'update': retained.selectNode(
            'loop-0',
            [tcp, quic],
            quic,
            automatic: true,
          ),
        },
      );
      final view = AccessSnapshot.fromJson(registered['Ok'] as Map);
      expect(view.graphs, hasLength(13));
      final profilePins = AccessSnapshot.endpoints(view.nodeProfile('loop-0'));
      expect(profilePins.map((p) => p.endpoint.transport), [
        UpstreamTransport.quic,
        UpstreamTransport.tcp,
      ]);
    },
    skip: path == null
        ? 'Set CIPHERRELAY_NATIVE_TEST_LIB to the fresh library'
        : false,
  );
  test(
    'native worker callbacks retain handles and own subscription lifetime',
    () async {
      final library = DynamicLibrary.open(path!);
      final operations = NativeProxyOperations(library: library);
      final create = library
          .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
            'proxy_create',
          );
      final handle = create();
      expect(handle, isNot(nullptr));
      final cache = await Directory.systemTemp.createTemp('native-start-');
      final reservation = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final port = reservation.port;
      await reservation.close();
      try {
        final started = await operations.run(
          'start',
          handle: handle,
          arguments: {
            'config': {
              'server_host': '127.0.0.1',
              'server_port': port,
              'local_port': port,
              'session_key': null,
              'cache_directory': cache.path,
              'auto_proxy': false,
              'udp_enabled': false,
              'udp_direct_fallback': false,
              'tun_enabled': false,
              'tun_fake_ip': false,
              'tun_dns_server': '223.5.5.5',
              'tun_bypass_processes': <String>[],
              'reverse_geo': false,
              'secure_transport': false,
              'negotiate_upstream': true,
              'set_system_proxy': false,
              'allow_lan': false,
            },
          },
        );
        expect(started['code'], 0);
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        origin.listen(
          (request) => request.response
            ..write('direct website')
            ..close(),
        );
        final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
        try {
          Future<Map> change(
            String action, [
            Map<String, Object?> args = const {},
          ]) async {
            final result = await operations.run(
              'site_rules',
              arguments: {'directory': cache.path, 'action': action, ...args},
            );
            expect(result['Err'], isNull, reason: '$action failed');
            return result['Ok'] as Map;
          }

          final node = {
            'node_id': 'local',
            'host': '127.0.0.1',
            'port': origin.port,
            'transport': 'tcp',
          };
          final saved = await change('set_graph', {
            'make_default': true,
            'graph': {
              'id': 'test',
              'name': 'Test graph',
              'chain': [node],
              'connect_timeout_ms': 500,
            },
          });
          expect(saved['default_graph'], 'test');
          final activity = saved['status']['graphs'].single as Map;
          if (activity.containsKey('flows')) {
            expect(activity['flows'], isEmpty);
            expect((await change('traffic'))['graphs'], isEmpty);
          }
          expect(saved['status']['running'], isTrue);
          final result = await change('resolve', {
            'site': 'https://example.org/a',
          });
          expect(result['preview']['chosen'], node);
          final paused = await change('set_enabled', {'enabled': false});
          expect(paused['scheduler']['enabled'], isFalse);
          expect(paused['status']['graphs'].single['active'], isFalse);

          final direct = await change('set', {
            'site': '127.0.0.1:${origin.port}',
            'target': {'action': 'direct'},
          });
          expect(direct['rules'], hasLength(1));
          final request = await client.getUrl(
            Uri.http('127.0.0.1:${origin.port}', '/'),
          );
          final response = await request.close().timeout(
            const Duration(seconds: 5),
          );
          expect(
            await response.transform(utf8.decoder).join(),
            'direct website',
          );
          if (activity.containsKey('flows')) {
            expect(
              (await change('traffic'))['graphs'],
              isEmpty,
              reason: 'A direct rule must never count as a graph selection.',
            );
          }
          Future<Map<String, dynamic>> access(String op, [AccessMap? edit]) =>
              operations.run(
                op,
                arguments: {'directory': cache.path, 'update': ?edit},
              );
          final snapshot = AccessSnapshot.fromJson(
            (await access('access_status_v1'))['Ok'] as Map,
          );
          expect(snapshot.running, isTrue);
          expect(snapshot.upstream, isNull);
          expect(
            snapshot
                .ordinary(
                  UpstreamEndpoint('127.0.0.1', port, UpstreamTransport.tcp),
                )
                ?.candidates
                .single
                .pin
                .endpoint
                .port,
            port,
          );
          final graph = RouteGraph.fromJson(saved['graphs'].single as Map);
          final policy = snapshot.edit(
            graphId: graph.id,
            settings: {
              'id': graph.id,
              'quality_failover': true,
              'wire': 'auto',
              'min_wire': 'v3',
              'tiers': [
                [0],
              ],
            },
          );
          final update = snapshot.update(policy, reviewed: graph);
          final applied = AccessSnapshot.fromJson(
            (await access('access_apply_v1', update))['Ok'] as Map,
          );
          final tcp = applied.selection(graph.id)!;
          expect(tcp.matches(graph), isTrue);
          expect(tcp.candidates.single.quality, ForwardingQuality.unknown);
          expect(tcp.candidates.single.pin.toPin(), node);
          expect(applied.selection(graph.id, 'dns')?.bound, isTrue);
          expect(
            (await access('access_apply_v1', update))['Err'],
            'access_conflict',
          );
          final removed = applied.edit(graphId: graph.id, settings: null);
          expect(
            (await access('access_apply_v1', applied.update(removed)))['Err'],
            isNull,
          );
          final restored = await change('set_default', {'graph_id': null});
          expect(restored['default_graph'], isNull);
          expect(restored['status']['graphs'].single['active'], isFalse);
          expect(
            (await change('delete_graph', {'id': 'test'}))['graphs'],
            isEmpty,
          );
        } finally {
          client.close(force: true);
          await origin.close(force: true);
        }
        final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
        socket.destroy();
        final pending = operations.run('stop', handle: handle);
        // A listener callback returns through Dart's event loop, never synchronously.
        var completed = false;
        unawaited(pending.then((_) => completed = true));
        expect(completed, isFalse);
        await pending;
        for (var i = 0; i < 30; i++) {
          await operations.run('stop_tun', handle: handle);
        }
      } finally {
        await operations.run('destroy', handle: handle);
        await cache.delete(recursive: true);
      }
      final listener = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        port,
      );
      await listener.close();
      await expectLater(
        operations.run('stop'),
        throwsA(isA<NativeOperationRejected>()),
      );
      final server = await operations.run(
        'start_subscription',
        arguments: {
          'port': 0,
          'config': {
            'local_port': 1080,
            'server_host': 'proxy.example',
            'udp_enabled': true,
            'reverse_geo': false,
          },
        },
      );
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      try {
        final response = await (await client.getUrl(
          Uri.parse('http://127.0.0.1:${server['port']}/clash'),
        )).close();
        expect(response.statusCode, 200);
        await response.drain<void>();
      } finally {
        client.close(force: true);
        await operations.run(
          'stop_subscription',
          arguments: {'id': server['id']},
        );
      }
      final rebound = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        server['port'] as int,
      );
      await rebound.close();
    },
    skip: path == null
        ? 'Set CIPHERRELAY_NATIVE_TEST_LIB to the fresh library'
        : false,
  );
}
