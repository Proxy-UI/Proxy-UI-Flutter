import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:proxy_ui/src/ffi/proxy_ffi.dart';
import 'package:proxy_ui/src/ffi/native_proxy_operations.dart';
import 'package:proxy_ui/src/models/traffic_usage.dart';
import 'package:proxy_ui/src/models/website_rule.dart';
import 'package:proxy_ui/src/providers/proxy_provider.dart';
import 'package:proxy_ui/src/services/local_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_proxy_service.dart';

class _Network extends HttpOverrides {}

/// Native rules and controller in a temporary profile; a fake proxy otherwise.
class _Proxy extends FakeProxyService {
  _Proxy(this.directory, this.operations);
  final Directory directory;
  final NativeProxyOperations operations;

  @override
  Future<Map<String, dynamic>> websiteRules(Map<String, Object?> change) =>
      operations.run(
        'site_rules',
        arguments: {'directory': directory.path, ...change},
      );

  @override
  Future<Map<String, dynamic>> localController(Map<String, Object?> request) =>
      operations.run(
        'local_controller',
        arguments: {
          ...request,
          if (request['action'] == 'start') 'directory': directory.path,
        },
      );

  @override
  Future<int> closeListenerSessions() async {
    calls.add('drain');
    return ProxyResult.ok;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = Platform.environment['CIPHERRELAY_NATIVE_TEST_LIB'];
  test(
    'authenticated requests use the live catalogue, switch through the provider and edit the shown rules',
    () async {
      final operations = NativeProxyOperations(
        library: DynamicLibrary.open(library!),
      );
      final catalogue = sampleCatalogue();
      final first = catalogue.nodes.first;
      final next = catalogue.nodes.last;
      SharedPreferences.setMockInitialValues(
        samplePreferences(catalogue, current: first.addr),
      );
      final directory = await Directory.systemTemp.createTemp(
        'website-rule-profile-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final proxy = _Proxy(directory, operations);
      final state = ProxyState(service: proxy);
      addTearDown(state.dispose);
      final initialized = Completer<void>();
      void onChange() {
        if (state.isInitialized && !initialized.isCompleted) {
          initialized.complete();
        }
      }

      state.addListener(onChange);
      onChange();
      await initialized.future;
      state.removeListener(onChange);
      final controller = state.localController;
      await controller.start();
      expect(controller.error, isNull);
      addTearDown(controller.stop);
      await HttpOverrides.runWithHttpOverrides(() async {
        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        addTearDown(() => client.close(force: true));
        Future<(int, Map)> request(
          String path, {
          Map? body,
          String? token,
          String? method,
        }) async {
          final uri = Uri.parse('${controller.url}/v1/$path');
          final req = await client.openUrl(
            method ?? (body == null ? 'GET' : 'POST'),
            uri,
          );
          req.headers.set(
            HttpHeaders.authorizationHeader,
            'Bearer ${token ?? controller.token}',
          );
          if (body != null) {
            req.headers.contentType = ContentType.json;
            req.write(jsonEncode(body));
          }
          final response = await req.close();
          return (
            response.statusCode,
            jsonDecode(await utf8.decoder.bind(response).join()) as Map,
          );
        }

        final today = usageDate(DateTime.now());
        final usageDirectory = await Directory(
          '${directory.path}/traffic-usage-v1',
        ).create();
        await File('${usageDirectory.path}/$today.json').writeAsString(
          jsonEncode({
            'date': today,
            'nodes': [
              {
                'node_id': first.nodeId,
                'endpoint': {
                  'host': first.host,
                  'port': first.port,
                  'transport': 'tcp',
                },
                'upload': 123,
                'download': 456,
              },
            ],
          }),
        );
        final dashboard = await operations.run(
          'traffic_usage',
          arguments: {'directory': directory.path},
        );
        final (code, usage) = await request('usage');
        expect(code, 200);
        expect(usage, dashboard);
        expect(TrafficUsage.read(dashboard).days.values.single.values.single, (
          upload: 123,
          download: 456,
        ));
        final (_, list) = await request('nodes');
        expect(
          (list['nodes'] as List).map((n) => n['id']),
          contains(next.nodeId),
        );
        await state.websiteRules.load();
        expect(state.websiteRules.ruleLimit, 1024);
        expect(await state.websiteRules.setRuleLimit(2048), isNull);
        expect((await request('rules/limit')).$2['rule_limit'], 2048);
        expect(
          (await request(
            'rules/limit',
            method: 'PUT',
            body: {'rule_limit': 4096},
          )).$1,
          200,
        );
        expect(state.websiteRules.ruleLimit, 4096);

        final rule = {
          'site': 'https://*web*.example/docs',
          'target': {
            'action': 'node',
            'node_id': next.nodeId,
            'transport': 'tcp',
          },
        };
        expect((await request('rules', method: 'PUT', body: rule)).$1, 200);
        // The page shows API edits without reloading.
        final shown = state.websiteRules.rules.single;
        expect(shown.site, '*web*.example:443');
        expect((shown.target as NodeTarget).endpoint.port, next.port);
        expect((await request('rules')).$2['rules'], hasLength(1));
        expect(
          (await state.websiteRules.resolve('https://myweb.example')).rule,
          '*web*.example:443',
        );
        expect(
          (await request(
            'rules',
            method: 'DELETE',
            body: {'site': '*web*.example:443'},
          )).$2['rules'],
          isEmpty,
        );
        expect(state.websiteRules.rules, isEmpty);

        // A controller edit must reach the same profile as the visible page.
        final published = await request(
          'routes/work',
          method: 'PUT',
          body: {
            'id': 'work',
            'name': 'Work',
            'chain': [
              {'node_id': next.nodeId, 'transport': 'tcp'},
            ],
            'make_default': true,
          },
        );
        expect(published.$1, 200);
        expect(state.websiteRules.defaultId, 'work');
        expect(
          state.websiteRules.graphs.single.chain.single.nodeId,
          next.nodeId,
        );
        await request('scheduler', method: 'PATCH', body: {'enabled': false});
        expect(state.websiteRules.policy.enabled, isFalse);
        await request(
          'routes/default',
          method: 'PUT',
          body: {'graph_id': null},
        );
        await request('routes/work', method: 'DELETE');
        expect(state.websiteRules.graphs, isEmpty);
        expect(state.websiteRules.defaultId, isNull);

        final selection = {
          'node_id': next.nodeId,
          'transport': 'tcp',
          'close_existing': true,
        };
        expect(
          (await request('switch', body: selection)).$2['error']['kind'],
          'not_running',
        );
        expect(await state.start(), isTrue);
        proxy.calls.clear();
        final (_, switched) = await request('switch', body: selection);
        expect(switched['active']['node_id'], next.nodeId);
        expect(state.currentNodeId, next.nodeId);
        expect(proxy.calls, ['switch ${next.host}:${next.port}', 'drain']);
        proxy.switchResult = ProxyResult.runtimeError;
        selection['node_id'] = first.nodeId;
        expect(
          (await request('switch', body: selection)).$2['error']['kind'],
          'switch_failed',
        );
        expect((await request('status')).$2['active']['node_id'], next.nodeId);
        expect(proxy.calls.where((call) => call == 'drain'), hasLength(1));

        // The same operations as MCP tools, answered by this provider.
        final mcp = await client.postUrl(Uri.parse(controller.mcpUrl!));
        mcp.headers
          ..set(HttpHeaders.authorizationHeader, 'Bearer ${controller.token}')
          ..set(HttpHeaders.acceptHeader, 'application/json, text/event-stream')
          ..contentType = ContentType.json;
        mcp.write(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'tools/call',
            'params': {
              'name': 'set_website_rule',
              'arguments': {'site': 'mcp.example', 'route': 'direct'},
            },
          }),
        );
        final called = jsonDecode(
          await utf8.decoder.bind(await mcp.close()).join(),
        ) as Map;
        final mcpState = called['result']['structuredContent'] as Map;
        expect(mcpState['active']['node_id'], next.nodeId);
        expect(state.websiteRules.rules.single.site, 'mcp.example');
        expect(
          await state.websiteRules.save(
            '*.mcp.example',
            const DirectTarget(),
            previous: 'mcp.example',
          ),
          isNull,
        );
        expect(state.websiteRules.rules.single.site, '*.mcp.example');

        // Restarting keeps the address and token an agent was set up with.
        final (url, token) = (controller.url, controller.token!);
        await controller.stop();
        await controller.start();
        expect((controller.url, controller.token), (url, token));
        expect((await request('rules/limit')).$2['rule_limit'], 4096);
        await controller.issueNewToken();
        expect((await request('nodes', token: token)).$1, 401);
        expect((await request('status')).$1, 200);
      }, _Network());
    },
    skip: library == null || !LocalController.supported
        ? 'Requires a staged desktop native library'
        : false,
  );
}
