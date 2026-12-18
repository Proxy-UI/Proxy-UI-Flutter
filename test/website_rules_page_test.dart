import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:proxy_ui/l10n/app_language.dart';
import 'package:proxy_ui/src/ffi/proxy_service.dart' show NodeProbeTarget;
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
  bool waitForSelection = false;

  @override
  Future<List<QuicSupport>> getQuicEndpoints(
    List<NodeProbeTarget> nodes, {
    String? sessionKey,
    int timeoutMs = 5000,
    int concurrency = 16,
  }) async {
    if (waitForSelection && nodes.length > 1) {
      return List.filled(nodes.length, QuicSupport.unknown);
    }
    return super.getQuicEndpoints(
      nodes,
      sessionKey: sessionKey,
      timeoutMs: timeoutMs,
      concurrency: concurrency,
    );
  }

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
    final previous = change['previous'];
    switch (change['action']) {
      case 'save_graph_v2':
      case 'set_graph':
        final graph = change['graph'] as Map;
        final id = graph['id'] as String;
        graphs[id] = graph;
        final edit = change['edit'] as Map?;
        if ((edit ?? change)['make_default'] == true) defaultId = id;
        if (edit != null) {
          access['generation'] = (access['generation'] as int) + 1;
          final policy = edit['policy'] as Map;
          final tiers = policy['tiers'] as List;
          final chain = graph['chain'] as List;
          access['policy'] = {
            'version': 1,
            'graphs': [policy],
          };
          access['selections'] = [
            {
              'graph_id': id,
              'service': 'tcp',
              'reason': 'saved_order',
              'bound': true,
              'selected': 0,
              'candidates': [
                for (final (i, pin) in chain.indexed)
                  {
                    'hop': pin,
                    'tier': tiers.isEmpty
                        ? i
                        : tiers.indexWhere((row) => row.contains(i)),
                    'failures': 0,
                    'distinct_targets': 0,
                  },
              ],
            },
          ];
        }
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
          'graph_editor_version': 2,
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

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  for (final split in [false, true]) {
    testWidgets(
      split
          ? 'individual protocol choices keep QUIC then TCP as two priorities'
          : 'choosing a node once groups both known ports without requiring v3',
      (tester) async {
        final service = _Rules(routing: true)..waitForSelection = !split;
        await showRules(tester, service, size: const Size(360, 740));
        expect(find.text('Access'), findsNothing);
        await press(tester, find.text('New graph'));
        await tester.enterText(find.byType(TextField).first, 'Home');
        Future<void> pick({bool quic = false}) async {
          await press(tester, find.text('Add node'));
          await tester.enterText(find.byType(TextField).last, '198.51.100.25');
          await tester.pumpAndSettle();
          if (quic) {
            await press(tester, find.byTooltip('Add a single protocol'));
            await press(tester, find.text('QUIC · 198.51.100.25:10811'));
          } else {
            await press(tester, find.text('198.51.100.25:1081').last);
          }
        }

        if (split) await pick(quic: true);
        await pick();
        await press(tester, find.text('Save'));
        final saved = service.changes.singleWhere(
          (m) => m['action'] == 'save_graph_v2',
        );
        final graph = saved['graph'] as Map;
        final edit = saved['edit'] as Map;
        final policy = edit['policy'] as Map;
        expect(edit['expected_generation'], 7);
        expect(edit['previous'], isNull);
        expect(edit['make_default'], isTrue);
        expect(policy['wire'], 'auto');
        expect(policy['min_wire'], 'legacy');
        expect(policy['legacy_baseline'], [0, 1]);
        expect(
          policy['tiers'],
          split
              ? []
              : [
                  [0, 1],
                ],
        );
        expect(
          (graph['chain'] as List).map((p) => p['port']),
          split ? [10811, 1081] : [1081, 10811],
        );
        await press(tester, find.text('Edit graph'));
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Backup 1'),
          ),
          split ? findsOneWidget : findsNothing,
        );
        await press(tester, find.text('Save'));
        final reopened = service.changes.lastWhere(
          (m) => m['action'] == 'save_graph_v2',
        );
        expect(reopened['graph'], graph);
        expect((reopened['edit'] as Map)['previous'], graph);
        expect((reopened['edit'] as Map)['policy'], policy);
        expect(service.edits, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final ordinary in [false, true]) {
    testWidgets(
      'review a blocked ${ordinary ? "single node" : "graph"} without resetting v3',
      (tester) async {
        final service = _Rules(routing: true);
        SharedPreferences.setMockInitialValues(
          samplePreferences(sampleCatalogue(), current: '198.51.100.25:1081'),
        );
        const node = '198.51.100.25:1081';
        const endpoints = [
          {'host': '198.51.100.25', 'port': 1081, 'transport': 'tcp'},
          {'host': '198.51.100.25', 'port': 10811, 'transport': 'quic'},
        ];
        final pins = [
          for (final ep in endpoints) {'node_id': node, ...ep},
        ];
        if (!ordinary) {
          service.defaultId = 'home';
          service.graphs['home'] = {
            'id': 'home',
            'name': 'Home',
            'chain': pins,
            'connect_timeout_ms': 3000,
          };
        }
        final setting = {
          if (ordinary) ...{
            'node_id': node,
            'endpoints': endpoints,
            'mode': 'auto',
          } else ...{
            'id': 'home',
            'quality_failover': true,
            'tiers': [
              [0, 1],
            ],
          },
          'wire': 'auto',
          'min_wire': 'v3',
          'legacy_baseline': [],
        };
        service.access.addAll({
          'running': true,
          'policy': {
            'version': 1,
            if (ordinary) 'upstream': setting,
            'graphs': [if (!ordinary) setting],
          },
          'selections': [
            {
              if (!ordinary) 'graph_id': 'home',
              'service': 'tcp',
              'bound': true,
              'reason': 'no_candidate',
              'candidates': [
                for (final (i, pin) in pins.indexed)
                  {
                    'hop': pin,
                    'tier': 0,
                    'service_unavailable': true,
                    'control_wire': 'v3',
                    'legacy_locked': i == 1,
                    'failures': 0,
                    'distinct_targets': 0,
                  },
              ],
            },
          ],
        });
        await showRules(tester, service, size: const Size(360, 740));
        await press(tester, find.text('Restore automatic selection'));
        expect(find.text('TCP · 198.51.100.25:1081'), findsOneWidget);
        expect(find.text('QUIC · 198.51.100.25:10811'), findsNothing);
        expect(service.edits, isEmpty);
        await press(tester, find.text('Restore automatic selection').last);
        final update = service.edits.single;
        expect(update['expected_generation'], 7);
        expect(update['expected_chains'], [if (!ordinary) pins]);
        expect(update.containsKey('reset_minimum'), isFalse);
        final policy = update['policy'] as Map;
        expect(
          ordinary ? policy['upstream'] : (policy['graphs'] as List).single,
          {
            ...setting,
            'min_wire': 'legacy',
            'legacy_baseline': [0],
          },
        );
        expect(find.text('Restore automatic selection'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a relay waiting for its exit keeps priority over a v3 backup', (
    tester,
  ) async {
    final service = _Rules(routing: true);
    final pins = [
      for (final (id, host, port) in [
        ('relay', '198.51.100.25', 11112),
        ('backup', '192.0.2.9', 1081),
      ])
        for (final carrier in ['tcp', 'quic'])
          {'node_id': id, 'host': host, 'port': port, 'transport': carrier},
    ];
    service.graphs['home'] = {
      'id': 'home',
      'name': 'Home',
      'chain': pins,
      'connect_timeout_ms': 3000,
    };
    service.defaultId = 'home';
    final candidates = [
      for (final (index, pin) in pins.indexed)
        <String, Object?>{
          'hop': pin,
          'tier': index ~/ 2,
          'control_wire': 'v3',
          if (index < 2)
            'forwarding_check': 'pending'
          else ...{
            'wire': 'v3',
            'v3_supported': true,
          },
          'reachable': true,
          'failures': 0,
          'distinct_targets': 0,
        },
    ];
    service.access.addAll({
      'running': true,
      'policy': {
        'version': 1,
        'graphs': [
          {
            'id': 'home',
            'quality_failover': true,
            'wire': 'auto',
            'min_wire': 'legacy',
            'tiers': [
              [0, 1],
              [2, 3],
            ],
            'legacy_baseline': [0, 1, 2, 3],
          },
        ],
      },
      'selections': [
        {
          'graph_id': 'home',
          'bound': true,
          'service': 'tcp',
          'selected': 1,
          'reason': 'preferred_quic',
          'candidates': candidates,
        },
      ],
    });
    await showRules(
      tester,
      service,
      size: const Size(360, 740),
      brightness: Brightness.dark,
      locale: const Locale('zh'),
    );
    expect(find.text('建连时验证出口'), findsNWidgets(2));
    expect(find.text('跳过'), findsNothing);
    expect(find.text('新连接首选 · QUIC 11112'), findsOneWidget);

    candidates[0].addAll({'forwarding_check': 'no_reply', 'wire': 'legacy'});
    candidates[1].addAll({
      'forwarding_check': 'confirmed',
      'wire': 'v3',
      'v3_supported': true,
    });
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('出口未确认 v3，允许 legacy'), findsOneWidget);
    expect(find.text('出口已确认 v3'), findsOneWidget);
    expect(find.text('跳过'), findsNothing);

    candidates[0].addAll({
      'wire': null,
      'legacy_locked': true,
      'service_unavailable': true,
    });
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('已锁定 v3，未收到出口确认'), findsOneWidget);
    expect(find.text('跳过'), findsOneWidget);
    candidates[0]['forwarding_check'] = 'no_exit';
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('中继暂无可用出口'), findsOneWidget);
    expect(find.text('已锁定 v3，未收到出口确认'), findsNothing);
    expect(find.text('新连接首选 · QUIC 11112'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
    expect(find.text('接入策略'), findsNothing);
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
    expect(find.textContaining('已保存节点有变化'), findsOneWidget);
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
    expect(find.text('接入策略'), findsNothing);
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
        '198.51.100.25',
        '203.0.113.10',
      ]);
      final edit =
          service.changes.lastWhere(
                (m) => m['action'] == 'save_graph_v2',
              )['edit']
              as Map;
      expect((edit['policy'] as Map)['tiers'], [
        [0, 1],
        [2],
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
