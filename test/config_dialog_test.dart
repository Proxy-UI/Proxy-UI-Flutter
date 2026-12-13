import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:proxy_ui/l10n/app_language.dart';
import 'package:proxy_ui/src/models/proxy_config.dart';
import 'package:proxy_ui/src/models/upstream_endpoint.dart';
import 'package:proxy_ui/src/providers/proxy_provider.dart';
import 'package:proxy_ui/src/screens/dashboard_page.dart';
import 'package:proxy_ui/src/services/desktop_settings.dart';
import 'package:proxy_ui/src/widgets/config_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toastification/toastification.dart';

import 'support/fake_proxy_service.dart';

Future<ProxyState> _state(WidgetTester tester) async {
  late ProxyState state;
  await tester.runAsync(() async {
    state = ProxyState(service: FakeProxyService());
    while (!state.isInitialized) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  });
  addTearDown(state.dispose);
  state.updateConfig(
    ProxyConfigModel(serverHost: 'old.example', setSystemProxy: false),
  );
  return state;
}

Future<void> _open(WidgetTester tester, ProxyState state) async {
  tester.view.physicalSize = const Size(1400, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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
          home: const Scaffold(body: ConfigDialog()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Set<UpstreamTransport> _carrier(WidgetTester tester) => tester
    .widget<SegmentedButton<UpstreamTransport>>(
      find.byKey(const Key('server-transport')),
    )
    .selected;

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a pasted QUIC address fills the carrier, host and port', (
    tester,
  ) async {
    final state = await _state(tester);
    await _open(tester, state);
    expect(_carrier(tester), {UpstreamTransport.tcp});
    expect(find.byKey(const Key('quic-help')), findsNothing);
    expect(find.text('Server Port'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('server-host')),
      'quic://node.example:10811',
    );
    await tester.pump();
    expect(_carrier(tester), {UpstreamTransport.quic});
    expect(_field(tester, 'server-host'), 'node.example');
    expect(_field(tester, 'server-port'), '10811');
    expect(find.text('Server port (UDP)'), findsOneWidget);
    // QUIC uses UDP for the carrier only. It must never opt users into a
    // physical bypass for their applications.
    final fallback = find.widgetWithText(SwitchListTile, 'Direct UDP fallback');
    expect(tester.widget<SwitchListTile>(fallback).value, isFalse);
    expect(find.byKey(const Key('quic-help')), findsOneWidget);
    // Nothing is running, so applying only saves and says nothing about it.
    expect(find.byKey(const Key('apply-impact')), findsNothing);

    await tester.tap(find.text('Apply configuration'));
    await tester.pumpAndSettle();
    expect(state.config.serverHost, 'quic://node.example');
    expect(state.config.serverPort, 10811);
    expect(state.config.udpDirectFallback, isFalse);
    // Let the confirmation toasts run out.
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('choosing TCP again keeps the host and port as typed', (
    tester,
  ) async {
    final state = await _state(tester);
    state.updateConfig(
      state.config.copyWith(
        serverHost: 'quic://node.example',
        serverPort: 1,
        udpDirectFallback: true,
      ),
    );
    await _open(tester, state);
    expect(_carrier(tester), {UpstreamTransport.quic});
    expect(_field(tester, 'server-host'), 'node.example');

    await tester.tap(find.text('TCP'));
    await tester.pump();
    expect(_carrier(tester), {UpstreamTransport.tcp});
    await tester.tap(find.text('Apply configuration'));
    await tester.pumpAndSettle();
    expect(state.config.serverHost, 'node.example');
    expect(state.config.serverPort, 1);
    expect(state.config.udpDirectFallback, isTrue);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('while connected, the dialog says what Apply will do', (
    tester,
  ) async {
    final state = await _state(tester);
    await tester.runAsync(state.start);
    await _open(tester, state);
    expect(find.byKey(const Key('apply-impact')), findsNothing);

    await tester.enterText(find.byKey(const Key('server-port')), '1082');
    await tester.pump();
    expect(
      find.text('Open connections stay on the current server.'),
      findsOneWidget,
    );

    await tester.tap(find.text('QUIC'));
    await tester.pump();
    expect(
      find.text('Open connections stay on the current server.'),
      findsOneWidget,
    );

    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pump();
    expect(find.text('Applying reconnects the proxy.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ConfigDialog switches TUN DNS presets live', (tester) async {
    final service = FakeProxyService();
    late ProxyState state;
    await tester.runAsync(() async {
      state = ProxyState(service: service);
      while (!state.isInitialized) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      state.updateConfig(
        ProxyConfigModel(serverHost: 'old.example', setSystemProxy: false),
      );
      await state.start();
      await state.setTunEnabled(true);
    });
    addTearDown(state.dispose);
    service.calls.clear();

    await _open(tester, state);
    final dnsField = tester.widget<TextField>(
      find.byKey(const Key('tunDnsServerField')),
    );
    expect(dnsField.decoration?.hintText, '223.5.5.5');
    expect(_field(tester, 'tunDnsServerField'), isEmpty);

    final cloudflareChip = find.byKey(const Key('tun-dns-preset-cloudflare'));
    await tester.ensureVisible(cloudflareChip);
    await tester.tap(cloudflareChip);
    await tester.pump();
    expect(_field(tester, 'tunDnsServerField'), '1.1.1.1');
    // Live DNS switching does not reconnect the running proxy or TUN.
    expect(find.byKey(const Key('apply-impact')), findsNothing);

    await tester.tap(find.text('Apply configuration'));
    await tester.pumpAndSettle();
    expect(state.config.tunDnsServer, '1.1.1.1');
    expect(service.calls, ['dns 1.1.1.1']);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Dashboard quick-switches TUN DNS presets live', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final service = FakeProxyService();
    late ProxyState state;
    await tester.runAsync(() async {
      state = ProxyState(service: service);
      while (!state.isInitialized) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      state.updateConfig(
        ProxyConfigModel(
          serverHost: 'old.example',
          tunDnsServer: '1.1.1.1',
          setSystemProxy: false,
        ),
      );
      await state.start();
      await state.setTunEnabled(true);
    });
    addTearDown(state.dispose);
    service.calls.clear();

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
            home: Scaffold(body: DashboardPage(onOpenNodes: (_) {})),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('DNS · Cloudflare (1.1.1.1)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tun-dns-menu-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tun-dns-menu-defaultFallback')));
    await tester.pumpAndSettle();
    expect(state.config.tunDnsServer, isEmpty);
    expect(service.calls, ['dns ']);
    expect(find.text('DNS · Default fallback'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });
}
