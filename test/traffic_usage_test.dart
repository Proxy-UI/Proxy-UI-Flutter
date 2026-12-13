import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:proxy_ui/l10n/app_language.dart';
import 'package:proxy_ui/src/models/traffic_usage.dart';
import 'package:proxy_ui/src/providers/proxy_provider.dart';
import 'package:proxy_ui/src/screens/usage/usage_page.dart';
import 'package:proxy_ui/src/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_proxy_service.dart';

Map<String, dynamic> _report({int download = 2048, bool partial = false}) => {
  'today': '2027-01-01',
  'retained_days': 30,
  'days': [
    if (!partial)
      for (final day in ['2026-12-02', '2026-12-03', '2026-12-31'])
        {
          'date': day,
          'nodes': [
            {
              'node_id': 'retired',
              'endpoint': {
                'host': 'older.example',
                'port': 443,
                'transport': 'quic',
              },
              'upload': 100,
              'download': 0,
            },
          ],
        },
    {
      'date': '2027-01-01',
      'nodes': [
        for (final id in [null, '203.0.113.10:1081'])
          {
            'node_id': ?id,
            'endpoint': {
              'host': '203.0.113.10',
              'port': 1081,
              'transport': 'tcp',
            },
            'upload': 512,
            'download': download,
          },
      ],
    },
  ],
};

class _Service extends FakeProxyService {
  final requests = <String?>[];
  bool fail = false;

  @override
  Future<Map<String, dynamic>> trafficUsage({String? knownToday}) async {
    requests.add(knownToday);
    if (fail) throw StateError('Profile unavailable');
    return _report(partial: knownToday != null);
  }
}

void main() {
  test('a refresh replaces today, preserves 29 local days and releases expired pins', () {
    final old = TrafficUsage.read(_report());
    expect(old.days.keys, isNot(contains(DateTime.utc(2026, 12, 2))));
    expect(old.days.length, 3);
    final same = TrafficUsage.read(_report(partial: true), previous: old);
    expect(identical(same, old), isTrue);
    final newer = TrafficUsage.read(
      _report(partial: true, download: 3000),
      previous: old,
    );
    final report = UsageReport(
      newer,
      30,
      (pin) => (
        id: pin.id ?? '203.0.113.10:1081',
        address: pin.endpoint!.address.label,
        country: '',
      ),
    );
    expect(report.total, (upload: 1224, download: 6000));
    expect(report.series.first.date, DateTime.utc(2026, 12, 3));
    expect(report.series[1].volume, noUsage);
    expect(report.ranking(null).first.value.total, 7024);
    expect(report.ranking(report.series.last.date), hasLength(1));
    final next = TrafficUsage.read({
      'today': '2027-01-02',
      'days': [],
    }, previous: newer);
    expect(next.days, isEmpty);
  });

  testWidgets(
    'a phone can select a day, inspect a node, resize, and stop polling in the background',
    (tester) async {
      tester.view.physicalSize = const Size(360, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final catalogue = sampleCatalogue();
      final service = _Service()..fail = true;
      SharedPreferences.setMockInitialValues(
        samplePreferences(catalogue, current: catalogue.nodes.first.addr),
      );
      late ProxyState state;
      await tester.runAsync(() async {
        state = ProxyState(service: service);
        while (!state.isInitialized) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await state.start();
      });
      addTearDown(state.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: buildAppTheme(const Color(0xff6750a4), Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: UsagePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      service.fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('203.0.113.10:1081'), findsOneWidget);
      expect(find.text('5.00 KB'), findsWidgets);
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();
      expect(find.text('retired'), findsOneWidget);
      await tester.ensureVisible(find.text('retired'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('retired'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(1180, 940);
      await tester.pumpAndSettle();
      await tester.tap(find.text('7 days'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Period'));
      await tester.pumpAndSettle();
      expect(find.text('retired'), findsOneWidget);
      expect(find.text('203.0.113.10:1081'), findsOneWidget);
      final plot = tester.getRect(find.byKey(const ValueKey('usage-plot')));
      await tester.tapAt(Offset(plot.left + 5, plot.center.dy));
      await tester.pumpAndSettle();
      expect(find.text('No proxy traffic on this day'), findsOneWidget);
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 11));
      expect(service.requests.last, '2027-01-01');
      expect(tester.binding.hasScheduledFrame, isFalse);
      final before = service.requests.length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(minutes: 1));
      expect(service.requests.length, before);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
      expect(service.requests.length, before);
    },
  );
}
