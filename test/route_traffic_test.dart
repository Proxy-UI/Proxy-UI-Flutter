import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:proxy_ui/l10n/app_language.dart';
import 'package:proxy_ui/src/providers/proxy_provider.dart';
import 'package:proxy_ui/src/screens/dashboard_page.dart';
import 'package:proxy_ui/src/screens/nodes/galaxy/galaxy_canvas.dart';
import 'package:proxy_ui/src/screens/nodes/galaxy/route_links.dart';
import 'package:proxy_ui/src/screens/nodes/nodes_page.dart';
import 'package:proxy_ui/src/services/desktop_settings.dart';
import 'package:proxy_ui/src/services/website_rules.dart';
import 'package:proxy_ui/src/theme/app_theme.dart';
import 'package:proxy_ui/src/widgets/config_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_proxy_service.dart';

class _Service extends FakeProxyService {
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
  String name = 'Day';
  Completer<Map<String, dynamic>>? stalled;

  List<Map<String, Object>> get rows => [
    {
      'graph_id': 'day',
      'active': true,
      'connections': 2,
      if (!legacy)
        'flows': [
          if (hits > 0) {...hk, 'routes_60s': hits, 'active_connections': 0},
          {...sg, 'routes_60s': 2, 'active_connections': 2},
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
      {
        'id': 'day',
        'name': name,
        'chain': [hk, sg],
        'connect_timeout_ms': 3000,
      },
      {
        'id': 'work',
        'name': 'Work',
        'chain': [hk],
        'connect_timeout_ms': 1000,
      },
    ],
    'default_graph': 'day',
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
    if (change['action'] == 'set_graph') {
      name = (change['graph'] as Map)['name'] as String;
    }
    reads++;
    return {'Ok': snapshot};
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
    MultiProvider(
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
  );
  await tester.pumpAndSettle();
  return state;
}

void main() {
  testWidgets(
    'the dashboard shares one sampler and redraws only changed flows',
    (tester) async {
      final service = _Service();
      final state = await _show(
        tester,
        service,
        DashboardPage(onOpenNodes: (_) {}),
        const Size(1320, 860),
      );
      expect(service.reads, 1);
      expect(find.byKey(const Key('route-hub-day')), findsOneWidget);
      expect(find.byKey(const Key('route-hub-work')), findsOneWidget);
      expect(find.text('Singapore'), findsOneWidget);
      final links = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<RouteLinks>()
          .single
          .links;
      expect(links, hasLength(5));
      expect(links[1].weight, greaterThan(links[2].weight));
      expect(links[1].active, isFalse);
      expect(links[2].active, isTrue);
      expect(links.last.weight, 0);
      expect(
        links.last.guide,
        isFalse,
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

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      service.hits = 0;
      await tester.pump(const Duration(seconds: 8));
      expect(service.polls - before, 5);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('route-pin-day-0')), findsNothing);
      expect(find.byKey(const Key('route-pin-work-0')), findsOneWidget);
      expect(traffic.value.total, (routes: 2, open: 3));
      await tester.tap(find.byKey(const Key('show-all-nodes')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<GalaxyCanvas>(find.byType(GalaxyCanvas)).showUpstream,
        isFalse,
      );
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
      await tester.tap(find.byKey(const Key('route-hub-work')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('route-details')), findsOneWidget);
      expect(find.text('0 in 60s · 1 open'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('route-pin-day-0')));
      await tester.pumpAndSettle();
      expect(find.text('Day · TCP'), findsOneWidget);
      expect(find.text('Work · TCP'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.blur_circular));
      await tester.pumpAndSettle();
      expect(find.byType(GalaxyCanvas), findsOneWidget);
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
    'a dense profile pages exact pins without reusing a stale country',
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
      final graphs = [
        for (int i = 0; i < 64; i++)
          {
            'id': 'g$i',
            'name': 'G$i ${'路由图' * 18}',
            'connect_timeout_ms': 1200,
            'chain': chain,
          },
      ];
      final rows = [
        for (final graph in graphs)
          {
            'graph_id': graph['id'],
            'active': true,
            'connections': 8,
            'flows': [
              for (final pin in chain)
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
      expect(find.byKey(const Key('route-pin-g0-0')), findsOneWidget);
      expect(find.text('Hong Kong'), findsNothing);
      expect(find.byKey(const Key('route-hub-g63')), findsNothing);
      await tester.tap(find.byTooltip('Next paths'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('route-pin-g0-0')), findsNothing);
      await tester.tap(find.byKey(const Key('filter-routes')));
      await tester.pumpAndSettle();
      final last = find.byWidgetPredicate(
        (item) => item is CheckedPopupMenuItem<String> && item.value == 'g63',
      );
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('route-hub-g63')), findsOneWidget);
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
