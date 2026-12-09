import 'package:flutter_test/flutter_test.dart';
import 'package:proxy_ui/src/ffi/proxy_service.dart';
import 'package:proxy_ui/src/models/proxy_config.dart';

void main() {
  test('malformed optional lists do not discard the saved endpoint', () {
    for (final value in [
      'bad',
      42,
      false,
      {'bad': true},
      null,
    ]) {
      final config = ProxyConfigModel.fromJson({
        'serverHost': 'saved.example',
        'serverPort': 1234,
        'tunBypassProcesses': value,
        'androidVpnPackages': value,
      });
      expect(config.serverHost, 'saved.example');
      expect(config.serverPort, 1234);
      expect(config.tunBypassProcesses, isEmpty);
      expect(config.androidVpnPackages, isEmpty);
    }
  });
  test('TUN resolver persists across imports and copies', () {
    expect(ProxyConfigModel.fromJson({}).tunDnsServer, isEmpty);
    expect(
      ProxyConfigModel.fromJson({'tunDnsServer': '223.5.5.5'}).tunDnsServer,
      '223.5.5.5',
    );
    final config = ProxyConfigModel.fromJson({'tunDnsServer': ' 10.20.30.53 '});
    expect(config.tunDnsServer, '10.20.30.53');
    expect(
      ProxyConfigModel.fromJson(config.toJson()).tunDnsServer,
      '10.20.30.53',
    );
    expect(
      config.copyWith(serverHost: 'other.test').tunDnsServer,
      '10.20.30.53',
    );
    expect(config.copyWith(tunDnsServer: '::1').tunDnsServer, '::1');
  });
  test('a blank TUN resolver is left out of saved and exported configs', () {
    final automatic = ProxyConfigModel.fromJson({});
    expect(automatic.toJson().containsKey('tunDnsServer'), isFalse);
    expect(ProxyConfigModel.fromJson(automatic.toJson()).tunDnsServer, isEmpty);
    final saved = ProxyConfigModel.fromJson({'tunDnsServer': '223.5.5.5'});
    expect(saved.toJson(), containsPair('tunDnsServer', '223.5.5.5'));
    final cleared = saved.copyWith(tunDnsServer: '');
    expect(cleared.toJson().containsKey('tunDnsServer'), isFalse);
  });
  test('the start request marks a blank TUN resolver as automatic', () {
    expect(tunDnsStartFields(''), {
      'tun_dns_server': '223.5.5.5',
      'tun_dns_automatic': true,
    });
    // An address saved by an earlier release stays an explicit choice.
    expect(tunDnsStartFields('223.5.5.5'), {'tun_dns_server': '223.5.5.5'});
    expect(tunDnsStartFields('10.20.30.53'), {'tun_dns_server': '10.20.30.53'});
  });
  test('TUN DNS presets match blank default and built-in resolvers', () {
    expect(TunDnsPreset.fromAddress(''), TunDnsPreset.defaultFallback);
    expect(TunDnsPreset.fromAddress('   '), TunDnsPreset.defaultFallback);
    expect(TunDnsPreset.fromAddress('1.1.1.1'), TunDnsPreset.cloudflare);
    expect(TunDnsPreset.fromAddress(' 8.8.8.8 '), TunDnsPreset.google);
    expect(TunDnsPreset.fromAddress('9.9.9.9'), TunDnsPreset.quad9);
    expect(TunDnsPreset.fromAddress('223.5.5.5'), TunDnsPreset.aliDns);
    expect(TunDnsPreset.fromAddress('119.29.29.29'), TunDnsPreset.dnspod);
    expect(TunDnsPreset.fromAddress('10.20.30.53'), isNull);
  });
  group('ProxyConfigModel', () {
    test(
      'legacy LOL exclusions enable the family while explicit opt-out survives',
      () {
        final legacy = ProxyConfigModel.fromJson({
          'tunBypassProcesses': ['League of Legends.exe', 'browser'],
        });
        expect(legacy.tunBypassWeGame, isTrue);
        expect(legacy.tunBypassProcesses, ['browser', 'league of legends']);
        expect(
          legacy.copyWith(serverHost: 'other.test').tunBypassWeGame,
          isTrue,
        );
        final disabled = legacy.copyWith(tunBypassWeGame: false);
        expect(
          ProxyConfigModel.fromJson(disabled.toJson()).tunBypassWeGame,
          isFalse,
        );
        expect(ProxyConfigModel.fromJson({}).tunBypassWeGame, isFalse);
      },
    );
    test('Fake-IP is opt-in for fresh and upgraded configurations', () {
      expect(ProxyConfigModel().tunFakeIp, isFalse);
      expect(ProxyConfigModel.fromJson({}).tunFakeIp, isFalse);
      final enabled = ProxyConfigModel.fromJson({'tunFakeIp': 'true'});
      expect(enabled.tunFakeIp, isTrue);
      expect(ProxyConfigModel.fromJson(enabled.toJson()).tunFakeIp, isTrue);
      expect(enabled.copyWith(serverHost: 'other.test').tunFakeIp, isTrue);
      expect(enabled.copyWith(tunFakeIp: false).tunFakeIp, isFalse);
    });
    test('protocol migration preserves legacy and explicit v2 selections', () {
      expect(ProxyConfigModel().secureTransport, isFalse);
      expect(ProxyConfigModel.fromJson({}).secureTransport, isFalse);
      final secure = ProxyConfigModel(secureTransport: true);
      expect(
        ProxyConfigModel.fromJson(secure.toJson()).secureTransport,
        isTrue,
      );
      expect(
        secure.copyWith(serverHost: 'new.example').secureTransport,
        isTrue,
      );
    });
    // New installs moved off 1080, which too many other proxy tools claim.
    // Imported configurations still fall back to 1080, covered below.
    test('uses 10801 as default local port', () {
      final config = ProxyConfigModel();
      expect(config.localPort, 10801);
    });

    test('fromJson falls back for invalid port values', () {
      final config = ProxyConfigModel.fromJson({
        'serverHost': 'example.com',
        'serverPort': -1,
        'localPort': 'invalid',
      });

      expect(config.serverPort, 1081);
      expect(config.localPort, 1080);
    });

    test('fromJson parses boolean strings', () {
      final config = ProxyConfigModel.fromJson({
        'autoProxy': 'false',
        'reverseGeo': 'true',
        'forceCodec': 'true',
      });

      expect(config.autoProxy, isFalse);
      expect(config.reverseGeo, isTrue);
    });
  });
}
