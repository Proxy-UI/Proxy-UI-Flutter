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
  _Rules({this.routing = false})
    : super(quicSupport: {'198.51.100.25:1081': const QuicSupport.at(10811)});

  final bool routing;
  final graphs = <String, Map>{};
  String? defaultId;
  bool enabled = true;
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
    });
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildAppTheme(Colors.indigo, brightness),
          home: const Scaffold(body: WebsiteRulesPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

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
