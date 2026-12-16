import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:proxy_ui/l10n/app_language.dart';
import 'package:proxy_ui/src/models/quic_support.dart';
import 'package:proxy_ui/src/models/route_graph.dart';
import 'package:proxy_ui/src/providers/proxy_provider.dart';
import 'package:proxy_ui/src/screens/website_rules_page.dart';
import 'package:proxy_ui/src/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_proxy_service.dart';

/// Keeps rules in memory the way the native store answers.
class _Rules extends FakeProxyService {
  _Rules({this.routing = false, this.accessReady})
    : super(quicSupport: {'198.51.100.25:1081': const QuicSupport.at(10811)});

  final bool routing;
  final Future<void>? accessReady;
  final edits = <Map<String, Object?>>[];
  final access = <String, Object?>{
    'generation': 7,
    'policy': {'version': 1, 'graphs': []},
    'selections': [],
  };

  @override
  Future<Map<String, dynamic>> accessOperation(
    String operation, [
    Map<String, Object?> arguments = const {},
  ]) async {
    if (accessReady case final ready?) await ready;
    if (operation == 'access_apply_v1') {
      final edit = arguments['update'] as Map<String, Object?>;
      edits.add(edit);
      access['policy'] = edit['policy'];
      access['generation'] = (access['generation'] as int) + 1;
    }
    return {'Ok': access};
  }

  final graphs = <String, Map>{};
  String? defaultId;
  bool enabled = true;
  int ruleLimit = 1024;
  final changes = <Map<String, Object?>>[];
  final rules = <String, Map<String, Object?>>{};

  @override
  Future<Map<String, dynamic>> websiteRules(Map<String, Object?> change) async {
    changes.add(change);
    final site = change['site'] as String?;
    final previous = change['previous'] as String?;
    switch (change['action']) {
      case 'set_graph':
        final graph = change['graph'] as Map;
        final id = graph['id'] as String;
        graphs[id] = graph;
        if (change['make_default'] == true) defaultId = id;
      case 'set_enabled':
        enabled = change['enabled'] as bool;
      case 'set_rule_limit':
        final limit = change['rule_limit'] as int;
        if (limit < rules.length) return {'Err': 'rule_limit_below_count'};
        ruleLimit = limit;
      case 'set' when site == 'not a site':
        return {'Err': 'invalid_rule'};
      case 'set':
        if (previous != null && previous != site) {
          rules.remove(previous);
        }
        rules[site!] = {'site': site, 'target': change['target']};
      case 'remove':
        rules.remove(site);
    }
    return {
      'Ok': {
        'rules': rules.values.toList(),
        'rule_limit': ruleLimit,
        if (routing) ...{
          'graphs': graphs.values.toList(),
          'default_graph': defaultId,
          'scheduler': {...const ProbePolicy().toJson(), 'enabled': enabled},
          'status': {'running': true, 'graphs': [], 'nodes': []},
        },
      },
    };
  }
}

void main() {
  setUp(() {
    final catalogue = sampleCatalogue();
    SharedPreferences.setMockInitialValues(
      samplePreferences(catalogue, current: catalogue.nodes[1].addr),
    );
  });

  Future<void> showRules(
    WidgetTester tester,
    _Rules service, {
    Size size = const Size(1200, 900),
    Brightness brightness = Brightness.light,
    Locale locale = const Locale('en'),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late ProxyState state;
    await tester.runAsync(() async {
      state = ProxyState(service: service);
      while (!state.isInitialized) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await state.lookUpQuicSupport();
      if (service.graphs.isNotEmpty) await state.websiteRules.load();
    });
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildAppTheme(Colors.indigo, brightness),
          home: const Scaffold(body: WebsiteRulesPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'access keeps the current pin and only authorizes selected alternatives',
    (tester) async {
      final service = _Rules(routing: true);
      final catalogue = sampleCatalogue();
      SharedPreferences.setMockInitialValues(
        samplePreferences(catalogue, current: '198.51.100.25:1081'),
      );
      await showRules(tester, service, size: const Size(390, 750));
      await tester.tap(find.text('Access'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Configure'));
      await tester.pumpAndSettle();
      final alternative = find.widgetWithText(
        CheckboxListTile,
        'QUIC · 198.51.100.25:10811',
      );
      expect(tester.widget<CheckboxListTile>(alternative).value, isFalse);
      await tester.ensureVisible(alternative);
      await tester.tap(alternative);
      await tester.pumpAndSettle();
      final legacy = find
          .widgetWithText(CheckboxListTile, 'TCP · 198.51.100.25:1081')
          .last;
      await tester.ensureVisible(legacy);
      await tester.pumpAndSettle();
      await tester.tap(legacy);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final update = service.edits.single;
      expect(update['expected_generation'], 7);
      expect(update['expected_chains'], isEmpty);
      expect(update.containsKey('reset_minimum'), isFalse);
      expect((update['policy'] as Map)['upstream'], {
        'node_id': '198.51.100.25:1081',
        'mode': 'auto',
        'wire': 'auto',
        'min_wire': 'legacy',
        'legacy_baseline': [0],
        'endpoints': [
          {'host': '198.51.100.25', 'port': 1081, 'transport': 'tcp'},
          {'host': '198.51.100.25', 'port': 10811, 'transport': 'quic'},
        ],
        'allow_advertised_ports': false,
        'dedicated_key': false,
        'setup_budget_ms': 4000,
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a saved baseline follows the exact port through an editor round trip',
    (tester) async {
      final service = _Rules(routing: true);
      SharedPreferences.setMockInitialValues(
        samplePreferences(sampleCatalogue(), current: '198.51.100.25:1081'),
      );
      final endpoints = [
        {'host': '198.51.100.25', 'port': 1081, 'transport': 'tcp'},
        {'host': '198.51.100.25.', 'port': 1082, 'transport': 'tcp'},
        {'host': '198.51.100.25', 'port': 10811, 'transport': 'quic'},
      ];
      service.access['policy'] = {
        'version': 1,
        'upstream': {
          'node_id': '198.51.100.25:1081',
          'endpoints': endpoints,
          'mode': 'auto',
          'wire': 'auto',
          'min_wire': 'legacy',
          'legacy_baseline': [1],
          'setup_budget_ms': 4000,
        },
      };
      await showRules(tester, service);
      await tester.tap(find.text('Access'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Configure'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final saved = (service.edits.single['policy'] as Map)['upstream'] as Map;
      expect(saved['endpoints'], endpoints);
      expect(saved['legacy_baseline'], [1]);
    },
  );

  testWidgets('graphs show isolation only after matching access arrives', (
    tester,
  ) async {
    final ready = Completer<void>();
    final service = _Rules(routing: true, accessReady: ready.future);
    const pins = [
      {
        'node_id': 'edge',
        'host': '198.51.100.25',
        'port': 10811,
        'transport': 'quic',
      },
      {
        'node_id': 'edge',
        'host': '198.51.100.25',
        'port': 1081,
        'transport': 'tcp',
      },
    ];
    service.graphs['fast'] = {
      'id': 'fast',
      'name': 'Fast',
      'chain': pins,
      'connect_timeout_ms': 3000,
    };
    service.defaultId = 'fast';
    service.graphs['manual'] = {
      'id': 'manual',
      'name': 'Manual',
      'chain': [pins.first],
      'connect_timeout_ms': 3000,
    };
    service.access.addAll({
      'running': true,
      'policy': {
        'version': 1,
        'graphs': [
          {
            'id': 'fast',
            'quality_failover': true,
            'tiers': [
              [0, 1],
            ],
          },
        ],
      },
      'selections': [
        {
          'graph_id': 'fast',
          'bound': true,
          'service': 'tcp',
          'selected': 1,
          'reason': 'alternative_isolated',
          'candidates': [
            for (final (i, pin) in pins.indexed)
              {
                'hop': pin,
                'wire': 'v3',
                'tier': 0,
                'reachable': true,
                'failures': i == 0 ? 3 : 0,
                'distinct_targets': i == 0 ? 2 : 0,
                'quality': i == 0 ? 'isolated' : 'healthy',
                if (i == 0) 'retry_in_ms': 17000,
              },
          ],
        },
      ],
    });
    await showRules(
      tester,
      service,
      size: const Size(390, 812),
      brightness: Brightness.dark,
      locale: const Locale('zh'),
    );
    expect(find.text('首选'), findsOneWidget);
    expect(find.text('备用 1'), findsOneWidget);
    expect(find.textContaining('转发质量'), findsNothing);
    expect(find.text('跳过'), findsNothing);

    ready.complete();
    await tester.pumpAndSettle();
    expect(find.text('同级择优'), findsOneWidget);
    expect(find.text('新连接首选 · TCP 1081'), findsOneWidget);
    expect(find.text('备用 1'), findsNothing);
    expect(find.text('另一条路径已隔离'), findsOneWidget);
    expect(find.textContaining('隔离'), findsWidgets);
    expect(find.text('跳过'), findsOneWidget);

    // Even identical pins cannot confirm a stale policy binding.
    final decision = (service.access['selections'] as List).single as Map;
    decision['bound'] = false;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.textContaining('已保存端点有变化'), findsOneWidget);
    expect(find.textContaining('转发质量'), findsNothing);
    expect(find.text('备用 1'), findsNothing);
    expect(find.text('新连接首选 · TCP 1081'), findsNothing);
    decision['bound'] = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('新连接首选 · TCP 1081'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Manual'));
    await tester.pumpAndSettle();
    expect(find.text('同级择优'), findsNothing);
    expect(find.text('首选'), findsOneWidget);
    expect(find.text('备用 1'), findsNothing);
    expect(find.textContaining('转发质量'), findsNothing);
    expect(find.text('跳过'), findsNothing);
    await tester.tap(find.text('接入策略'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(ExpansionTile).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('TCP · 198.51.100.25:1081'), findsOneWidget);
    await tester.tap(find.byType(ExpansionTile).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('隔离'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a node rule pins the endpoint the editor shows', (tester) async {
    final service = _Rules();
    await showRules(tester, service);
    expect(find.text('No website rules yet'), findsOneWidget);

    await tester.tap(find.text('Add rule').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'not a site');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter a domain'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '*.example.org:443');
    await tester.pump();
    await tester.tap(find.text('Node'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '198.51.100.25');
    await tester.pumpAndSettle();
    await tester.tap(find.text('198.51.100.25:1081').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('QUIC · 10811'));
    await tester.pumpAndSettle();
    expect(
      find.text('New connections go to 198.51.100.25:10811 over QUIC.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(service.changes.last, {
      'action': 'set',
      'site': '*.example.org:443',
      'target': {
        'action': 'node',
        'node_id': '198.51.100.25:1081',
        'host': '198.51.100.25',
        'port': 10811,
        'transport': 'quic',
      },
    });
    expect(find.text('Port 443'), findsOneWidget);
    expect(
      find.textContaining('Hong Kong · 198.51.100.25:10811'),
      findsOneWidget,
    );

    // Editing a rule can rename its site and toggle subdomain scope atomically.
    await tester.tap(find.byTooltip('Edit rule'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, '*. All subdomains'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(service.changes.last['previous'], '*.example.org:443');
    expect(service.changes.last['site'], 'example.org:443');
    expect(service.rules.keys.single, 'example.org:443');

    await tester.tap(find.byTooltip('Delete rule'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete rule'));
    await tester.pumpAndSettle();
    expect(service.rules, isEmpty);
    expect(find.text('No website rules yet'), findsOneWidget);
  });

  testWidgets('rule limit can be raised with a large saved list', (
    tester,
  ) async {
    final service = _Rules();
    for (var i = 0; i < 1024; i++) {
      final site = 'host-$i.example';
      service.rules[site] = {
        'site': site,
        'target': {'action': 'direct'},
      };
    }
    await showRules(tester, service);
    expect(find.text('host-1023.example'), findsNothing);
    await tester.tap(find.text('1024 / 1024 rules'));
    await tester.pumpAndSettle();
    final input = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(input, '1');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Choose a limit at least as large as the number of saved rules.',
      ),
      findsOneWidget,
    );
    await tester.enterText(input, '2048');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('1024 / 2048 rules'), findsOneWidget);

    await tester.tap(find.text('Add rule'));
    await tester.pumpAndSettle();
    await tester.enterText(input, '*media*');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('1025 / 2048 rules'), findsOneWidget);
    expect(service.rules.containsKey('*media*'), isTrue);

    // A controller edit may drop the list below the filter threshold.
    await tester.enterText(find.byType(TextField), 'host-1023');
    await tester.pumpAndSettle();
    service.rules.removeWhere((site, _) => site != '*media*');
    final state = tester
        .element(find.byType(WebsiteRulesPage))
        .read<ProxyState>();
    await state.websiteRules.load();
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Edit rule'), findsOneWidget);
  });

  testWidgets(
    'compact mobile layout and inline staleness warning render cleanly',
    (tester) async {
      final service = _Rules()
        ..rules['media.example.tv'] = {
          'site': 'media.example.tv',
          'target': {
            'action': 'node',
            'node_id': '198.51.100.25:1081',
            'host': '198.51.100.25',
            'port': 2000,
            'transport': 'tcp',
          },
        };
      await showRules(
        tester,
        service,
        size: const Size(360, 800),
        brightness: Brightness.dark,
      );
      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('The catalogue now lists 198.51.100.25:1081.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Add rule'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('new graph restores a lost IME during dialog entry', (
    tester,
  ) async {
    await showRules(tester, _Rules(routing: true));
    await tester.tap(find.text('New graph'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    expect(editor.widget.focusNode.hasFocus, isTrue);
    // The platform can close the initial input connection as the new route
    // takes focus. A second tap must not be necessary to start typing.
    tester.testTextInput.closeConnection();
    await tester.pumpAndSettle();
    expect(editor.widget.focusNode.hasFocus, isTrue);
    tester.testTextInput.enterText('Work');
    await tester.pump();
    expect(find.text('Work'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Opening the picker during entry must not transfer focus back to
    // the empty name when the first route finishes animating.
    await tester.tap(find.text('New graph'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    await tester.tap(find.text('Add node'));
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('203.0.113.10');
    await tester.pump();
    final fields = tester.widgetList<EditableText>(find.byType(EditableText));
    expect(fields.first.controller.text, isEmpty);
    expect(fields.last.controller.text, '203.0.113.10');
  });

  testWidgets(
    'mobile route editor preserves priority through binding and pause',
    (tester) async {
      final service = _Rules(routing: true);
      await showRules(
        tester,
        service,
        size: const Size(360, 800),
        brightness: Brightness.dark,
      );
      Future<void> tap(Finder button) async {
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await tap(find.text('New graph'));
      // enterText(finder, ...) would explicitly focus the field and hide a
      // missed keyboard connection on the very first dialog.
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'gong',
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 0, end: 4),
        ),
      );
      await tester.pump();
      tester.testTextInput.enterText('工作');
      await tester.pump();
      expect(find.text('工作'), findsOneWidget);
      for (final address in ['203.0.113.10', '198.51.100.25']) {
        await tap(find.text('Add node'));
        await tester.enterText(find.byType(TextField).last, address);
        await tester.pumpAndSettle();
        await tap(
          find
              .descendant(
                of: find.byType(AlertDialog).last,
                matching: find.byType(ListTile),
              )
              .first,
        );
      }
      await tap(find.byKey(const Key('route-rank-1')));
      await tap(
        find.byWidgetPredicate(
          (item) => item is CheckedPopupMenuItem<int> && item.value == 0,
        ),
      );
      await tap(find.text('Save'));
      final graph = service.graphs.values.single;
      expect(graph['name'], '工作');
      expect(service.defaultId, graph['id']);
      expect((graph['chain'] as List).map((n) => n['host']), [
        '198.51.100.25',
        '203.0.113.10',
      ]);

      await tap(find.text('Add rule').first);
      await tester.enterText(find.byType(TextField), 'api.example.org');
      await tap(find.text('Graph'));
      await tap(find.text('Save'));
      expect(service.rules.values.single['target'], {
        'action': 'graph',
        'graph_id': graph['id'],
      });
      await tap(find.text('Scheduler').first);
      await tap(find.text('Pause schedule'));
      expect(service.enabled, isFalse);
      expect(find.text('Resume schedule'), findsOneWidget);
      await tap(find.text('Probe settings'));
      await tap(find.text('Cancel'));
      await tap(find.text('Agent access').first);
      await tap(find.text('REST'));
      expect(find.text('GET /v1/scheduler'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
