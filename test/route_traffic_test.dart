import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:proxy_ui/l10n/app_language.dart';
import 'package:proxy_ui/src/models/quic_support.dart';
import 'package:proxy_ui/src/models/upstream_endpoint.dart';
import 'package:proxy_ui/src/providers/proxy_provider.dart';
import 'package:proxy_ui/src/screens/dashboard_page.dart';
import 'package:proxy_ui/src/screens/nodes/galaxy/galaxy_canvas.dart';
import 'package:proxy_ui/src/screens/nodes/galaxy/galaxy_painter.dart';
import 'package:proxy_ui/src/screens/nodes/nodes_page.dart';
import 'package:proxy_ui/src/services/desktop_settings.dart';
import 'package:proxy_ui/src/services/website_rules.dart';
import 'package:proxy_ui/src/theme/app_theme.dart';
import 'package:proxy_ui/src/widgets/config_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toastification/toastification.dart';

import 'support/fake_proxy_service.dart';

class _Service extends FakeProxyService {
  _Service({super.quicSupport});

  static const hk = {
    'node_id': '198.51.100.25:1081',
    'host': '198.51.100.25',
    'port': 1081,
    'transport': 'tcp',
  };
  static const sg = {
    'node_id': '198.51.100.31:1081',
    'host': '198.51.100.31',
    'port': 1081,
    'transport': 'tcp',
  };
  int reads = 0, polls = 0;
  int hits = 20;
  bool legacy = false;
  bool paused = false;
  List<Map> day = [hk, sg], work = [hk];
  Map<String, Object?>? lastEdit;
  String name = 'Day';
  Completer<Map<String, dynamic>>? stalled;

  List<Map<String, Object>> get rows => [
    {
      'graph_id': 'day',
      'active': true,
      'connections': 2,
      if (!legacy)
        'flows': [
          if (hits > 0)
            {
              ...hk,
              'routes_60s': hits,
              'active_connections': 0,
              'recent_selection': true,
            },
          {
            ...sg,
            'routes_60s': 2,
            'active_connections': 2,
            'active_v3': 1,
            'active_legacy': 1,
          },
        ],
    },
    {
      'graph_id': 'work',
      'active': true,
      'connections': 1,
      if (!legacy)
        'flows': [
          {...hk, 'routes_60s': 0, 'active_connections': 1},
        ],
    },
  ];

  Map<String, dynamic> get snapshot => {
    'rules': [
      {
        'site': '*.example.org',
        'target': {'action': 'graph', 'graph_id': 'work'},
      },
    ],
    'graphs': [
      {'id': 'day', 'name': name, 'chain': day, 'connect_timeout_ms': 3000},
      {'id': 'work', 'name': 'Work', 'chain': work, 'connect_timeout_ms': 1000},
    ],
    'default_graph': 'day',
    'graphs_paused': paused,
    'status': {'running': true, 'graphs': rows, 'nodes': []},
  };

  @override
  Future<Map<String, dynamic>> websiteRules(Map<String, Object?> change) async {
    if (change['action'] == 'traffic') {
      polls++;
      if (stalled case final blocked?) return blocked.future;
      return {
        'Ok': {'graphs': rows},
      };
    }
    if (change['action'] == 'set_graphs_paused') {
      lastEdit = change;
      paused = change['paused'] as bool;
    }
    if (change['action'] == 'promote_graph_node') {
      lastEdit = change;
      final node = change['node'] as Map;
      final chain = change['id'] == 'work' ? work : day;
      chain.removeWhere(
        (pin) =>
            pin['host'] == node['host'] &&
            pin['port'] == node['port'] &&
            pin['transport'] == node['transport'],
      );
      chain.insert(0, node);
      if (change['resume'] == true) paused = false;
    }
    if (change['action'] == 'set_graph') {
      name = (change['graph'] as Map)['name'] as String;
    }
    reads++;
    return {'Ok': snapshot};
  }
}

class _Manual extends _Service {
  _Manual()
    : super(quicSupport: {'203.0.113.11:1081': const QuicSupport.at(10812)}) {
    paused = true;
  }
  int generation = 5;
  List autoNodes = [];
  Map? upstream = {
    'node_id': '203.0.113.11:1081',
    'mode': 'auto',
    'wire': 'auto',
    'min_wire': 'legacy',
    'legacy_baseline': [0],
    'endpoints': [
      {'host': '203.0.113.11', 'port': 1081, 'transport': 'tcp'},
      {'host': '203.0.113.11', 'port': 10812, 'transport': 'quic'},
    ],
  };

  @override
  Map<String, dynamic> get snapshot => {
    ...super.snapshot,
    'graph_editor_version': 2,
  };

  @override
  Future<Map<String, dynamic>> accessOperation(
    String operation, [
    Map<String, Object?> arguments = const {},
  ]) async {
    if (operation == 'access_apply_v1') {
      final update = arguments['update'] as Map;
      expect(update['expected_generation'], generation);
      generation++;
      final policy = update['policy'] as Map;
      upstream = policy['upstream'] as Map?;
      autoNodes = policy['auto_nodes'] as List? ?? [];
    }
    return {
      'Ok': {
        'generation': generation,
        'running': true,
        'policy': {'version': 1, 'upstream': upstream, 'auto_nodes': autoNodes},
        'selections': [],
      },
    };
  }
}

class _Grouped extends _Service {
  _Grouped()
    : super(
        quicSupport: {
          '198.51.100.25:1081': const QuicSupport.at(10811),
          '203.0.113.11:1081': const QuicSupport.at(10812),
        },
      ) {
    day = [
      _Service.hk,
      {..._Service.hk, 'port': 10811, 'transport': 'quic'},
      _Service.sg,
    ];
  }

  int? next = 1;
  bool failed = false;
  int decisions = 0;

  @override
  List<Map<String, Object>> get rows => paused
      ? [
          for (final row in super.rows)
            {...row, 'active': false, 'connections': 0, 'flows': []},
        ]
      : super.rows;

  @override
  Future<Map<String, dynamic>> accessOperation(
    String operation, [
    Map<String, Object?> arguments = const {},
  ]) async {
    expect(operation, 'access_status_v1');
    decisions++;
    if (failed) return {'Err': 'unavailable'};
    return {
      'Ok': {
        'generation': 5,
        'running': true,
        'policy': {
          'version': 1,
          'upstream': {'node_id': '203.0.113.11:1081', 'mode': 'auto'},
          'graphs': [
            {
              'id': 'day',
              'quality_failover': true,
              'tiers': [
                [0, 1],
                [2],
              ],
            },
          ],
        },
        'selections': [
          {
            'bound': true,
            'service': 'tcp',
            'selected': next,
            'reason': 'saved_order',
            'candidates': [
              for (final (transport, port) in [('tcp', 1081), ('quic', 10812)])
                {
                  if (transport == 'tcp') 'active': {'v3': 2, 'legacy': 0},
                  'hop': {
                    'node_id': '203.0.113.11:1081',
                    'host': '203.0.113.11',
                    'port': port,
                    'transport': transport,
                  },
                  'tier': 0,
                  'failures': 0,
                  'distinct_targets': 0,
                },
            ],
          },
          {
            'graph_id': 'day',
            'bound': true,
            'service': 'tcp',
            'selected': next,
            'reason': next == 1 ? 'faster_response' : 'saved_order',
            'candidates': [
              for (final (i, pin) in day.indexed)
                {
                  'hop': pin,
                  'wire': 'legacy',
                  'control_wire': 'v3',
                  'tier': i == 2 ? 1 : 0,
                  'reachable': true,
                  'quality': 'healthy',
                  'checked_ago_ms': decisions * 2000,
                  'failures': 0,
                  'distinct_targets': 0,
                },
            ],
          },
        ],
      },
    };
  }
}

Future<ProxyState> _show(
  WidgetTester tester,
  _Service service,
  Widget screen,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final catalogue = sampleCatalogue();
  SharedPreferences.setMockInitialValues(
    samplePreferences(catalogue, current: catalogue.nodes[1].addr),
  );
  late ProxyState state;
  await tester.runAsync(() async {
    state = ProxyState(service: service);
    while (!state.isInitialized) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await state.start(), isTrue);
  });
  addTearDown(state.dispose);
  await tester.pumpWidget(
    ToastificationWrapper(
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: state),
          ChangeNotifierProvider(create: (_) => DesktopSettings()),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildAppTheme(Colors.indigo, Brightness.dark),
          home: Scaffold(body: screen),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

void main() {
  testWidgets(
    'first catalogue connection is automatic and a failed pin keeps it automatic',
    (tester) async {
      final service = _Manual()..upstream = null;
      final node = sampleCatalogue().nodes[1];
      final state = await _show(
        tester,
        service,
        NodesPage(initialSelection: node.storageKey),
        const Size(1280, 900),
      );
      await state.lookUpQuicSupport();
      await tester.pumpAndSettle();
      // Before a click, the old TCP selection already negotiates both pins.
      expect(service.autoNodes.single['wire'], 'auto');
      expect(service.autoNodes.single['endpoints'].first['transport'], 'tcp');
      final auto = find.widgetWithText(ChoiceChip, 'Automatic');
      expect(tester.widget<ChoiceChip>(auto).selected, isTrue);
      await tester.tap(find.byKey(const Key('node-connect')));
      await tester.pumpAndSettle();
      final registered = service.autoNodes.single as Map;
      expect(registered['node_id'], node.nodeId);
      expect(registered['wire'], 'auto');
      expect(registered['pinned_endpoint'], isNull);
      expect(registered['legacy_baseline'], [0, 1]);
      expect(registered['endpoints'], [
        {'host': '203.0.113.11', 'port': 10812, 'transport': 'quic'},
        {'host': '203.0.113.11', 'port': 1081, 'transport': 'tcp'},
      ]);
      expect(state.configuredEndpoint?.port, 10812);

      service.switchResult = -1;
      await tester.tap(find.byKey(const Key('carrier-tcp')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('node-connect')));
      await tester.pumpAndSettle();
      expect(state.configuredEndpoint?.port, 10812);
      expect(service.autoNodes.single, registered);
      expect(service.generation, 9);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'single node choices pin either carrier and keep the saved automatic profile',
    (tester) async {
      final service = _Manual();
      final id = sampleCatalogue().nodes[1].storageKey;
      final saved = service.upstream!;
      final state = await _show(
        tester,
        service,
        NodesPage(initialSelection: id),
        const Size(1280, 900),
      );
      await state.lookUpQuicSupport();
      await tester.pumpAndSettle();
      Future<void> connect(Finder choice) async {
        await tester.tap(choice);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('node-connect')));
        await tester.pumpAndSettle();
      }

      await connect(find.byKey(const Key('carrier-tcp')));
      expect(service.upstream, {...saved, 'pinned_endpoint': 0});
      await connect(find.byKey(const Key('carrier-quic')));
      expect(service.upstream, {...saved, 'pinned_endpoint': 1});
      expect(state.configuredEndpoint?.port, 10812);
      await connect(find.widgetWithText(ChoiceChip, 'Automatic'));
      expect(service.upstream, saved);
      expect(state.configuredEndpoint?.port, 1081);
      expect(state.websiteRules.graphsPaused, isTrue);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'a live choice can change without traffic or moving a previous connection',
    (tester) async {
      final service = _Grouped();
      UpstreamTransport? opened;
      final state = await _show(
        tester,
        service,
        DashboardPage(
          onOpenNodes: (location) => opened = location?.pin?.endpoint.transport,
        ),
        const Size(1320, 860),
      );
      final flows = state.websiteRules.traffic.value;
      final bar = find.byKey(const Key('galaxy-next-day'));
      expect(bar, findsOneWidget);
      expect(find.text('Next connection · QUIC 10811'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('current-route')),
          matching: find.textContaining('v3 ×1 · legacy ×1'),
        ),
        findsOneWidget,
      );
      expect(find.text('Next connection · QUIC 10812'), findsNothing);
      expect(find.text('Priority 1 · 2 paths'), findsOneWidget);
      expect(find.text('Priority 2 · 1 path'), findsOneWidget);
      expect(find.byKey(const Key('galaxy-pin-day-0')), findsNothing);
      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(opened, UpstreamTransport.quic);
      await tester.tap(find.byKey(const Key('current-route')));
      await tester.pumpAndSettle();
      expect(opened, UpstreamTransport.tcp);
      await tester.tap(find.byKey(const Key('galaxy-graph-details')));
      await tester.pumpAndSettle();
      final details = find.byKey(const Key('route-details'));
      expect(
        find.descendant(
          of: details,
          matching: find.text('Session protocol legacy · Management v3'),
        ),
        findsNWidgets(3),
      );
      expect(
        find.descendant(
          of: details,
          matching: find.text('Open connections · 2'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: details,
          matching: find.text('Next connection · QUIC 10811'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      Future<void> tick() async {
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
      }

      // A slow traffic sample must not keep the old preference on screen.
      final pending = service.stalled = Completer();
      await tester.pump(const Duration(seconds: 1));
      service.next = 0;
      await tick();
      expect(find.text('Next connection · TCP 1081'), findsOneWidget);
      expect(state.websiteRules.traffic.value, same(flows));
      service.stalled = null;
      pending.complete({
        'Ok': {'graphs': service.rows},
      });
      service.next = null;
      await tick();
      expect(find.textContaining('Next connection ·'), findsNothing);
      service.failed = true;
      await tick();
      expect(bar, findsNothing);
      expect(find.byKey(const Key('galaxy-pin-day-0')), findsNothing);
      service.failed = false;
      service.next = 1;
      await tick();
      expect(find.text('Next connection · QUIC 10811'), findsOneWidget);
      expect(service.lastEdit, isNull);
      expect(await state.websiteRules.setGraphsPaused(true), isNull);
      await tick();
      expect(find.text('Next connection · QUIC 10811'), findsNothing);
      expect(find.text('Next connection · QUIC 10812'), findsOneWidget);
      expect(find.text('TCP 1081 · v3 ×2'), findsOneWidget);
      final pausedPolls = service.polls;
      service.next = 0;
      await tick();
      expect(find.text('Next connection · TCP 1081'), findsOneWidget);
      expect(service.polls, pausedPolls);
      expect(await state.websiteRules.setGraphsPaused(false), isNull);
      await tick();
      expect(await state.stop(), isTrue);
      await tick();
      expect(find.textContaining('Next connection ·'), findsNothing);
      opened = null;
      await tester.tap(find.byKey(const Key('connection-location')));
      await tester.pumpAndSettle();
      expect(opened, isNull);
      expect(details, findsOneWidget);
      expect(find.textContaining('Next connection ·'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      final calls = service.decisions;
      await tick();
      expect(service.decisions, calls);
    },
  );

  testWidgets(
    'the dashboard shares one sampler and redraws only changed flows',
    (tester) async {
      final service = _Service();
      String? opened;
      final state = await _show(
        tester,
        service,
        DashboardPage(onOpenNodes: (location) => opened = location?.id),
        const Size(1320, 860),
      );
      expect(service.reads, 1);
      await tester.tap(find.byKey(const Key('current-route')));
      await tester.pumpAndSettle();
      expect(
        opened,
        state.nodes
            .firstWhere((n) => n.nodeId == _Service.sg['node_id'])
            .storageKey,
        reason: 'An open stream wins over a larger closed count.',
      );
      final exit = opened;
      opened = null;
      await tester.tap(find.byKey(const Key('connection-location')));
      await tester.pumpAndSettle();
      expect(opened, exit);
      final canvas = find.byType(GalaxyCanvas);
      final initial = tester.widget<GalaxyCanvas>(canvas);
      final camera = tester.state(canvas);
      expect(initial.hubs.map((h) => h.id), ['day', 'work']);
      expect(find.text('SG'), findsOneWidget);
      expect(initial.routes, hasLength(3));
      final day = initial.routes.where((r) => r.hub.id == 'day');
      final short = day.singleWhere((r) => r.planet.id != exit);
      final open = day.singleWhere((r) => r.planet.id == exit);
      final work = initial.routes.singleWhere((r) => r.hub.id == 'work');
      expect(short.density, greaterThan(open.density));
      expect(short.active, isFalse);
      expect(
        short.flowing,
        isTrue,
        reason: 'A short request closed before the last poll.',
      );
      expect(open.active, isTrue);
      expect(work.planet, same(short.planet));
      expect(work.density, 0);
      expect(
        work.flowing,
        isTrue,
        reason: 'Long streams survive the rolling window.',
      );
      final before = service.polls;
      final traffic = state.websiteRules.traffic;
      final original = traffic.value;
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(service.polls - before, 5);
      expect(service.reads, 1);
      expect(identical(original, traffic.value), isTrue);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
      await tester.pumpAndSettle();
      final view =
          (tester
                      .widget<CustomPaint>(
                        find.byKey(const Key('galaxy-canvas')),
                      )
                      .painter!
                  as GalaxyPainter)
              .view;
      // Connected exits and recent traffic alone must not schedule frames.
      await tester.binding.delayed(const Duration(milliseconds: 250));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(view.time, 0);
      await tester.dragFrom(const Offset(720, 190), const Offset(75, 30));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(view.time, greaterThan(0));
      expect(traffic.value, same(original));
      final beforeHide = service.polls;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final stopped = view.time;
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      service.hits = 0;
      await tester.pump(const Duration(seconds: 8));
      expect(service.polls, beforeHide);
      expect(view.time, stopped);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(view.time, stopped);
      expect(traffic.value.total, (routes: 2, open: 3));
      expect(tester.state(canvas), same(camera));
      expect(tester.widget<GalaxyCanvas>(canvas).showUpstream, isFalse);
      final map = tester.widget<GalaxyCanvas>(find.byType(GalaxyCanvas));
      expect(map.routes.where((r) => r.active), hasLength(2));
      expect(map.routes.where((r) => r.guide), hasLength(1));
      expect(find.byKey(const Key('galaxy-chain')), findsOneWidget);
      final inMap = service.polls;
      service.hits = 3;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(service.polls, inMap + 1);
      final updated = tester.widget<GalaxyCanvas>(find.byType(GalaxyCanvas));
      expect(updated.scene, same(map.scene));
      expect(updated.routes.where((r) => r.guide), isEmpty);
      expect(view.time, stopped);
      await tester.binding.delayed(const Duration(milliseconds: 300));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(const SizedBox());
      final done = service.polls;
      await tester.pump(const Duration(seconds: 3));
      expect(service.polls, done);
    },
  );

  testWidgets(
    'a phone can inspect a graph, its shared endpoint and the full catalogue',
    (tester) async {
      final service = _Service();
      await _show(tester, service, const NodesPage(), const Size(360, 812));
      final sky = find.byKey(const Key('galaxy-canvas'));
      final view =
          (tester.widget<CustomPaint>(sky).painter! as GalaxyPainter).view;
      final hit = view.hits.singleWhere((hit) => hit.graphId == 'work');
      await tester.tapAt(tester.getTopLeft(sky) + hit.center);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('route-details')), findsOneWidget);
      expect(find.text('0 in 60s · 1 open'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(
        view.hits.singleWhere((h) => h.graphId == 'work').center,
        hit.center,
      );
      await tester.tap(find.byKey(const Key('galaxy-pin-work-0')));
      await tester.pumpAndSettle();
      expect(find.text('Day · TCP'), findsOneWidget);
      expect(find.text('Work · TCP'), findsOneWidget);
      tester.widget<GalaxyCanvas>(find.byType(GalaxyCanvas)).onSelect(null);
      await tester.pumpAndSettle();
      expect(find.byType(GalaxyCanvas), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a focused planet switches only after success and can lead a saved graph',
    (tester) async {
      final service = _Service();
      final id = sampleCatalogue().nodes
          .firstWhere((n) => n.nodeId == _Service.sg['node_id'])
          .storageKey;
      final state = await _show(
        tester,
        service,
        NodesPage(initialSelection: id),
        const Size(1240, 820),
      );
      final view =
          (tester
                      .widget<CustomPaint>(
                        find.byKey(const Key('galaxy-canvas')),
                      )
                      .painter
                  as GalaxyPainter)
              .view;
      final planet = view.hits.singleWhere((hit) => hit.id == id);
      expect(planet.center.dx, closeTo((1240 - 408) / 2, 1));
      expect(planet.center.dy, lessThan(700));
      expect(find.text('Use this node'), findsOneWidget);
      service.switchResult = -1;
      await tester.tap(find.byKey(const Key('node-connect')));
      await tester.pumpAndSettle();
      expect(service.lastEdit, isNull);
      expect(state.websiteRules.graphsPaused, isFalse);
      service.switchResult = 0;
      await tester.tap(find.byKey(const Key('node-connect')));
      await tester.pumpAndSettle();
      expect(service.calls.last, 'switch 198.51.100.31:1081');
      expect(state.websiteRules.graphsPaused, isTrue);
      expect(state.websiteRules.defaultId, 'day');
      expect(
        tester.widget<GalaxyCanvas>(find.byType(GalaxyCanvas)).showUpstream,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('promote-route-node')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('promote-day')));
      await tester.pumpAndSettle();
      expect(service.lastEdit, {
        'action': 'promote_graph_node',
        'id': 'day',
        'node': _Service.sg,
        'resume': true,
      });
      expect(state.websiteRules.graphsPaused, isFalse);
      expect(state.websiteRules.graph('day')!.chain.map((p) => p.toPin()), [
        _Service.sg,
        _Service.hk,
      ]);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('galaxy-pin-day-1')));
      await tester.pumpAndSettle();
      expect(
        view.selected,
        state.nodes
            .firstWhere((n) => n.nodeId == _Service.hk['node_id'])
            .storageKey,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a pinned QUIC port stays local to the inspected planet and its actions',
    (tester) async {
      final quic = {..._Service.hk, 'port': 10811, 'transport': 'quic'};
      final service = _Service(
        quicSupport: const {'198.51.100.25:1081': QuicSupport.at(10811)},
      )..day = [quic, _Service.sg];
      final state = await _show(
        tester,
        service,
        const NodesPage(expandGalaxy: true),
        const Size(390, 820),
      );
      final node = state.nodes.firstWhere((n) => n.nodeId == quic['node_id']);
      String address() => tester
          .widget<GalaxyCanvas>(find.byType(GalaxyCanvas))
          .scene
          .planetOf(node.storageKey)!
          .planet
          .node
          .address;
      expect(address(), node.addr);
      await tester.tap(find.byKey(const Key('galaxy-pin-day-0')));
      await tester.pumpAndSettle();
      expect(state.preferredCarrier, UpstreamTransport.tcp);
      expect(address(), '198.51.100.25:10811');
      final promote = find.byKey(const Key('promote-route-node'));
      await tester.ensureVisible(promote);
      await tester.tap(promote);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('promote-work')));
      await tester.pumpAndSettle();
      expect(service.lastEdit?['node'], quic);
      expect(service.lastEdit?['id'], 'work');
      expect(state.websiteRules.graph('work')!.chain.map((p) => p.toPin()), [
        quic,
        _Service.hk,
      ]);
      final connect = find.byKey(const Key('node-connect'));
      await tester.ensureVisible(connect);
      await tester.tap(connect);
      await tester.pumpAndSettle();
      expect(service.calls, contains('switch quic://198.51.100.25:10811'));
      expect(state.websiteRules.graphsPaused, isTrue);
      final tcp = find.byKey(const Key('carrier-tcp'));
      await tester.ensureVisible(tcp);
      await tester.tap(tcp);
      await tester.pumpAndSettle();
      expect(address(), node.addr);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      tester.widget<GalaxyCanvas>(find.byType(GalaxyCanvas)).onSelect(null);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('galaxy-pin-work-0')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'editing a route above settings preserves a pending server change',
    (tester) async {
      final service = _Service();
      await _show(tester, service, const ConfigDialog(), const Size(1024, 950));
      await tester.enterText(
        find.byKey(const Key('server-host')),
        'draft.example',
      );
      await tester.ensureVisible(find.byKey(const Key('route-summary')));
      await tester.tap(find.byKey(const Key('route-summary')));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Updated');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(service.name, 'Updated');
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Default · Updated'), findsOneWidget);
      expect(find.text('draft.example'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a dense profile keeps stale pins inspectable without inventing destinations',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final service = _Service();
      final state = await _show(
        tester,
        service,
        const NodesPage(),
        const Size(320, 568),
      );
      final chain = [
        for (int i = 0; i < 8; i++) {..._Service.hk, 'port': 9000 + i},
      ];
      final valid = [
        for (final node in state.nodes.take(8))
          {
            'node_id': node.nodeId,
            'host': node.endpoint!.host,
            'port': node.endpoint!.port,
            'transport': 'tcp',
          },
      ];
      final graphs = [
        for (int i = 0; i < 64; i++)
          {
            'id': 'g$i',
            'name': 'G$i ${'路由图' * 18}',
            'connect_timeout_ms': 1200,
            'chain': i == 0 ? chain : valid,
          },
      ];
      final rows = [
        for (final graph in graphs)
          {
            'graph_id': graph['id'],
            'active': true,
            'connections': 8,
            'flows': [
              for (final pin in (graph['chain']! as List<Map>))
                {...pin, 'routes_60s': 120, 'active_connections': 1},
            ],
          },
      ];
      service.stalled = Completer();
      state.websiteRules.replace({
        'graphs': graphs,
        'rules': [],
        'default_graph': 'g0',
        'status': {'nodes': [], 'running': true, 'graphs': rows},
      });
      await tester.pumpAndSettle();
      expect(state.websiteRules.traffic.value.total, (
        routes: 61440,
        open: 512,
      ));
      final first = tester.widget<GalaxyCanvas>(find.byType(GalaxyCanvas));
      expect(first.hubs.first.id, 'g0');
      expect(first.hubs, hasLength(4));
      expect(first.routes, hasLength(24));
      expect(first.routes.where((r) => r.hub.id == 'g0'), isEmpty);
      expect(find.byKey(const Key('galaxy-pin-g0-0')), findsOneWidget);
      expect(find.text('Hong Kong'), findsNothing);
      await tester.tap(find.byKey(const Key('galaxy-choose-graph')));
      await tester.pumpAndSettle();
      final last = find.byWidgetPredicate(
        (item) => item is CheckedPopupMenuItem<String> && item.value == 'g63',
      );
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('galaxy-pin-g63-0')), findsOneWidget);
      final updated = tester.widget<GalaxyCanvas>(find.byType(GalaxyCanvas));
      expect(updated.scene, same(first.scene));
      expect(updated.hubs.first.id, 'g63');
      expect(updated.routes, hasLength(24));
      expect(updated.routes.where((r) => r.hub.id == 'g63'), hasLength(8));
      await tester.pumpWidget(const SizedBox());
      service.stalled!.complete({
        'Ok': {'graphs': []},
      });
    },
  );

  testWidgets(
    'old native data, stalled reads and stop never invent a selected pin',
    (tester) async {
      final service = _Service()..legacy = true;
      final store = WebsiteRules(service);
      addTearDown(store.dispose);
      store.listenerChanged(true);
      store.watchTraffic();
      await tester.pump(const Duration(seconds: 3));
      expect(service.polls, 0);
      expect(store.traffic.value.available, isFalse);
      service.legacy = false;
      await store.refresh();
      final pending = service.stalled = Completer();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 2));
      expect(service.polls, 1);
      store.listenerChanged(false);
      pending.complete({
        'Ok': {'graphs': service.rows},
      });
      await tester.pump(const Duration(seconds: 2));
      expect(store.traffic.value.hasTraffic, isFalse);
      expect(service.polls, 1);
      store.unwatchTraffic();
    },
  );
}
