import '../models/upstream_endpoint.dart';

import 'package:proxy_ui/l10n/app_language.dart';

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants.dart';

import '../ffi/proxy_ffi.dart';
import '../ffi/proxy_service.dart';
import '../ffi/apple_packet_tunnel_proxy_service.dart';
import '../services/build_capabilities.dart';
import '../models/adaptive_access.dart';
import '../models/node_catalog_preferences.dart';
import '../models/node_group_model.dart';
import '../models/node_health.dart';
import '../models/node_model.dart';
import '../models/proxy_config.dart';
import '../models/quic_support.dart';
import '../models/socks5_link.dart';
import '../services/desktop_log_service.dart';
import '../services/android_vpn_service.dart';
import '../services/subscription_service.dart';
import '../services/local_controller.dart';
import '../services/website_rules.dart';
import '../services/adaptive_access.dart';

/// What applying a configuration or selecting a node does to a running proxy.
enum SwitchImpact {
  /// Nothing is running, or nothing that is running changes.
  none,

  /// Only the endpoint changes: new sessions use it, open ones keep theirs.
  newSessions,

  /// Another host while TUN routes exclude the current one: capture restarts.
  restartsTun,

  /// Other settings change, so the listener and any capture restart.
  reconnects,
}

enum _ApplyPlan {
  unchanged,
  save,
  switchUpstream,
  bypassOnly,
  dnsOnly,
  restart,
}

/// Proxy state provider for UI.
class ProxyState extends ChangeNotifier with WidgetsBindingObserver {
  final ProxyService _service;
  final DesktopLogService _desktopLogService;
  ProxyConfigModel _config = ProxyConfigModel();
  bool _isRunning = false;
  bool _localOnly = false;
  bool get isLocalOnly => _isRunning && _localOnly;
  bool _isProxyTransitioning = false;
  bool _isTunRunning = false;
  bool _isTunBusy = false;
  String? _lastError;
  final ListQueue<LogEntry> _logs = ListQueue<LogEntry>();
  List<LogEntry>? _filteredLogs;
  StreamSubscription<LogEntry>? _logSubscription;
  StreamSubscription<void>? _connectionSubscription;
  Timer? _logNotificationTimer;
  Timer? _connectionTimer;

  /// Bumped when the log buffer changes.
  ///
  /// The log view listens to this rather than to the provider itself. Native
  /// traffic produces hundreds of entries per second, and routing that through
  /// `notifyListeners` rebuilt every screen and re-ran the tray update queue
  /// ten times a second — including while the window was hidden to the tray,
  /// which is where this app spends most of its life.
  final ValueNotifier<int> logRevision = ValueNotifier<int>(0);
  int _minLogLevel = ProxyService.defaultLogLevel;

  Future<Map<String, dynamic>> trafficUsage({String? knownToday}) =>
      _service.trafficUsage(knownToday: knownToday);

  /// Website rules and the loopback API keep their own listeners, so their
  /// changes do not rebuild every screen that watches this state.
  late final AdaptiveAccess access = AdaptiveAccess(_service);
  late final WebsiteRules websiteRules = WebsiteRules(
    _service,
    readAccess: access.read,
  );
  late final LocalController localController = LocalController(
    _service,
    this,
    websiteRules,
  );

  // Subscription service
  SubscriptionService? _subscriptionService;
  bool _subscriptionServiceRunning = false;
  bool _subscriptionServiceBusy = false;
  int _subscriptionServicePort = 8080;
  String? _clashUrl;
  String? _shadowrocketUrl;

  // Node management
  List<NodeInfo> _nodes = [];
  bool _isLoadingNodes = false;
  String? _nodesError;
  String? _currentNodeId; // Track which node is currently connected
  List<NodeGroupModel> _groups = [];
  String? _groupsError;

  // Independent node server config
  // Supersedes the earlier flat host/port/key fields; the loader below still
  // migrates those legacy preference keys.
  NodeCatalogPreferences _nodeCatalogPreferences =
      const NodeCatalogPreferences();
  Timer? _nodeCatalogSaveTimer;

  /// Tests in flight, by [_testKey]: a node can be under test over one
  /// carrier and not the other.
  final Set<String> _verifyingNodes = <String>{};

  /// SOCKS5 links by node, once a node has answered; null when it serves none.
  final Map<String, Socks5Link?> _socks5Links = <String, Socks5Link?>{};
  final Set<String> _socks5Lookups = <String>{};

  /// QUIC answers by node since the catalogue was last loaded. A node with
  /// no entry has not answered, or could not.
  final Map<String, QuicSupport> _quicSupport = <String, QuicSupport>{};
  bool _quicAsked = false;

  /// Bumped when the catalogue or its key changes, so a late answer about
  /// the previous catalogue is dropped.
  int _quicGeneration = 0;
  bool _isInitialized = false;
  bool _isDisposed = false;

  static const int maxLogs = 1000;
  static const String _configKey = 'proxy_config';
  static const String _nodeCatalogPreferencesKey = 'node_catalog_preferences';
  static const String _legacyNodesServerConfigKey = 'nodes_server_config';
  static const String _legacyNodeLatenciesKey = 'node_latencies';
  final bool _enableTunOnStartup;

  ProxyState({
    this._enableTunOnStartup = false,
    ProxyService? service,
    DesktopLogService? desktopLogService,
  }) : _service =
           service ??
           (BuildCapabilities.usesPacketTunnel
               ? ApplePacketTunnelProxyService()
               : ProxyService()),
       _desktopLogService = desktopLogService ?? DesktopLogService() {
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  ProxyConfigModel get config => _config;
  bool get isRunning => _isRunning;
  bool get isProxyOperationInProgress => _isProxyTransitioning;
  bool get isTunRunning => _isTunRunning;
  bool get isTunBusy => _isTunBusy;
  String? get lastError => _lastError;

  /// The buffered entry count. Reading this used to copy the whole buffer.
  int get logCount => _logs.length;
  int get minLogLevel => _minLogLevel;

  /// Entries at or above the current threshold.
  ///
  /// Cached because the log view reads this on every frame it rebuilds, and
  /// re-filtering a full buffer per read is pure waste while traffic flows.
  List<LogEntry> get filteredLogs {
    return _filteredLogs ??= List<LogEntry>.unmodifiable(
      _logs.where(
        (e) => LogLevel.includes(threshold: _minLogLevel, entryLevel: e.level),
      ),
    );
  }

  // Subscription service getters
  bool get subscriptionServiceRunning => _subscriptionServiceRunning;
  bool get subscriptionServiceBusy => _subscriptionServiceBusy;
  int get subscriptionServicePort => _subscriptionServicePort;
  String? get clashUrl => _clashUrl;
  String? get shadowrocketUrl => _shadowrocketUrl;

  // Node management getters
  List<NodeInfo> get nodes => _nodes;
  bool get isLoadingNodes => _isLoadingNodes;
  String? get nodesError => _nodesError;
  String? get currentNodeId => _currentNodeId;
  List<NodeGroupModel> get groups => _groups;
  String? get groupsError => _groupsError;
  String get nodesServerHost => _nodeCatalogPreferences.serverHost;
  int get nodesServerPort => _nodeCatalogPreferences.serverPort;
  String? get nodesSessionKey => _nodeCatalogPreferences.sessionKey;
  bool get sortNodesByLatency => _nodeCatalogPreferences.sortByLatency;
  bool get isInitialized => _isInitialized;
  bool get hasLocalLogStorage => _desktopLogService.enabled;

  void _safeNotifyListeners() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  Future<void> _init() async {
    _service.initLogging();
    _logSubscription = ProxyService.logStream.listen(_onLog);
    try {
      await _loadConfig();
      if (_isDisposed) return;
      _connectionSubscription = _service.connectionChanges.listen((_) {
        _reconcileConnection(forceNotify: true);
      });
      await _service.initializePlatform();
      if (_isDisposed) return;
      _connectionTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _reconcileConnection(),
      );
      _reconcileConnection();
      // Agents configured against the API expect it back after a restart.
      unawaited(localController.restore());
    } catch (error, stackTrace) {
      debugPrint('ProxyState init failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    } finally {
      // The UI waits on this flag, so it has to be set even when loading threw.
      _isInitialized = true;
      _safeNotifyListeners();
    }
  }

  void _onLog(LogEntry entry) {
    _logs.addLast(entry);
    _filteredLogs = null;
    if (!entry.persisted) unawaited(_persistLog(entry));
    if (_logs.length > maxLogs) {
      _logs.removeFirst();
    }
    if (entry.level >= 3) _reconcileConnection();

    // A new log line is neither. Native traffic can produce hundreds per
    // second, so announce it on a separate channel at a human-visible cadence;
    // only the log view is listening.
    _logNotificationTimer ??= Timer(const Duration(milliseconds: 100), () {
      _logNotificationTimer = null;
      if (!_isDisposed) logRevision.value++;
    });
  }

  void _setRunning(bool value) {
    if (_isRunning == value) return;
    _isRunning = value;
    if (!_isDisposed) websiteRules.listenerChanged(value);
  }

  void _reconcileConnection({bool forceNotify = false}) {
    if (_isDisposed || _isProxyTransitioning || _isTunBusy) return;
    final running = _service.isRunning;
    final tunRunning = _service.isTunRunning;
    final connectionChanged =
        running != _isRunning || tunRunning != _isTunRunning;
    final lostCapture = _isTunRunning && !tunRunning;
    _setRunning(running);
    if (!running) _localOnly = false;
    _isTunRunning = tunRunning;
    if (lostCapture) {
      _config = _config.copyWith(tunEnabled: false);
      if (Platform.isAndroid) {
        unawaited(_service.stopAndroidVpnInterface());
      }
      unawaited(_saveConfig());
    }
    // Connection events can carry a new error even without a state change.
    if (connectionChanged || forceNotify) {
      _lastError = _service.lastError ?? _lastError;
      _safeNotifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reconcileConnection();
  }

  Future<void> _persistLog(LogEntry entry) async {
    try {
      await _desktopLogService.write(entry);
    } on FileSystemException catch (error) {
      debugPrint('Failed to persist desktop log: ${error.message}');
    } catch (error) {
      debugPrint('Failed to persist desktop log: $error');
    }
  }

  Future<void> openLogDirectory() => _desktopLogService.openLogDirectory();

  /// Drains the pending log queue to disk.
  ///
  /// The tray quit and the TUN elevation handoff both end in `exit`, which
  /// skips Dart finalizers; without this the buffered entries that explain why
  /// the app was shutting down are exactly the ones that get lost.
  Future<void> flushDesktopLogs() => _desktopLogService.dispose();

  Future<void> _loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final configJson = prefs.getString(_configKey);
    if (configJson != null) {
      try {
        _config = _supportedConfig(
          ProxyConfigModel.fromJson(jsonDecode(configJson)),
        );
        if (!_enableTunOnStartup && _config.tunEnabled) {
          // TUN changes system routes and is intentionally not restored after a
          // normal app launch. It must be enabled explicitly for each session.
          _config = _config.copyWith(tunEnabled: false);
        }
        _safeNotifyListeners();
      } catch (_) {
        // Ignore invalid config
      }
    }
    final nodeCatalogJson = prefs.getString(_nodeCatalogPreferencesKey);
    var nodeCatalogLoaded = false;
    if (nodeCatalogJson != null) {
      try {
        _nodeCatalogPreferences = NodeCatalogPreferences.fromJson(
          jsonDecode(nodeCatalogJson) as Map<String, dynamic>,
        );
        nodeCatalogLoaded = true;
      } catch (_) {
        // Ignore damaged UI preferences and retain safe defaults.
      }
    }
    // Show the last known catalogue straight away. Refreshing stays explicit,
    // so opening the nodes page no longer costs a round trip to the server.
    if (_nodeCatalogPreferences.nodes.isNotEmpty) {
      _nodes = List<NodeInfo>.of(_nodeCatalogPreferences.nodes);
      for (final node in _nodes) {
        node.latencyMs = _nodeCatalogPreferences.latencyFor(node);
      }
    }
    if (!nodeCatalogLoaded) {
      final legacyServerJson = prefs.getString(_legacyNodesServerConfigKey);
      final legacyLatenciesJson = prefs.getString(_legacyNodeLatenciesKey);
      if (legacyServerJson != null || legacyLatenciesJson != null) {
        try {
          _nodeCatalogPreferences = NodeCatalogPreferences.fromLegacyJson(
            server: legacyServerJson == null
                ? const {}
                : jsonDecode(legacyServerJson) as Map<String, dynamic>,
            latencies: legacyLatenciesJson == null
                ? const {}
                : jsonDecode(legacyLatenciesJson) as Map<String, dynamic>,
          );
          await _saveNodeCatalogPreferences();
        } catch (_) {
          // Ignore damaged legacy preferences and retain safe defaults.
        }
      }
    }
    if (_enableTunOnStartup) {
      unawaited(_resumeElevatedTun());
    }
  }

  Future<void> _resumeElevatedTun() async {
    // The unelevated instance releases the local port immediately after it
    // launches this process. Retry briefly so the handoff never reports a
    // false bind failure while the old listener is shutting down.
    for (
      var attempt = 0;
      attempt < 20 && !_isRunning && !_isDisposed;
      attempt++
    ) {
      if (await start()) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!_isRunning || _isDisposed) return;
    await setTunEnabled(true);
  }

  Future<void> _saveConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_configKey, jsonEncode(_config.toJson()));
    } catch (error, stackTrace) {
      debugPrint('Failed to persist proxy config: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _saveNodeCatalogPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setString(
        _nodeCatalogPreferencesKey,
        jsonEncode(_nodeCatalogPreferences.toJson()),
      ),
      prefs.setString(
        _legacyNodesServerConfigKey,
        jsonEncode({
          'host': _nodeCatalogPreferences.serverHost,
          'port': _nodeCatalogPreferences.serverPort,
          'sessionKey': _nodeCatalogPreferences.sessionKey,
        }),
      ),
      prefs.setString(
        _legacyNodeLatenciesKey,
        jsonEncode(_nodeCatalogPreferences.legacyLatencies),
      ),
    ]);
  }

  void _scheduleNodeCatalogSave() {
    _nodeCatalogSaveTimer?.cancel();
    _nodeCatalogSaveTimer = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(_saveNodeCatalogPreferences()),
    );
  }

  void updateConfig(ProxyConfigModel config) {
    _config = _supportedConfig(config);
    unawaited(_saveConfig());
    _safeNotifyListeners();
  }

  /// Apply an explicitly confirmed draft. Publish/persist it only after the
  /// listener and capture have started, and keep the lifecycle locked through
  /// rollback so another button cannot interleave a start or node switch.
  Future<bool> applyConfig(ProxyConfigModel draft) =>
      _applyConfig(draft, allowLiveDns: true);

  Future<bool> _applyConfig(
    ProxyConfigModel draft, {
    required bool allowLiveDns,
  }) async {
    if (_isDisposed) return false;
    if (_isProxyTransitioning || _isTunBusy) {
      _lastError = appStrings.proxyOperationIsAlreadyInProgress;
      _safeNotifyListeners();
      return false;
    }
    final candidate = _supportedConfig(draft);
    if (candidate.serverHost.trim().isEmpty ||
        !_isValidPort(candidate.serverPort) ||
        !_isValidPort(candidate.localPort)) {
      _lastError = appStrings.invalidConfiguration;
      _safeNotifyListeners();
      return false;
    }
    if (UpstreamEndpoint.tryFromHost(
          candidate.serverHost,
          candidate.serverPort,
        ) ==
        null) {
      _lastError = appStrings.invalidConfiguration;
      _safeNotifyListeners();
      return false;
    }
    if (candidate.tunDnsServer.isNotEmpty &&
        InternetAddress.tryParse(candidate.tunDnsServer) == null) {
      _lastError = appStrings.invalidTunDnsServer;
      _safeNotifyListeners();
      return false;
    }
    final previous = _config;
    _lastError = null;
    final wasTunRunning = _isTunRunning;
    final plan = _applyPlan(previous, candidate);
    if (plan == _ApplyPlan.unchanged) return true;
    if (plan == _ApplyPlan.save) {
      _config = candidate;
      _followConfiguredCarrier(previous);
      await _saveConfig();
      _safeNotifyListeners();
      return true;
    }

    if (plan == _ApplyPlan.switchUpstream) {
      _isProxyTransitioning = true;
      _safeNotifyListeners();
      try {
        final result = await _service.switchUpstream(
          serverHost: candidate.serverHost,
          serverPort: candidate.serverPort,
        );
        if (result != ProxyResult.ok) {
          _lastError = _service.lastError ?? ProxyResult.message(result);
          return false;
        }
        _config = candidate;
        _currentNodeId = null;
        _followConfiguredCarrier(previous);
        await _saveConfig();
        return true;
      } catch (error) {
        _lastError = error.toString();
        return false;
      } finally {
        _isProxyTransitioning = false;
        _safeNotifyListeners();
      }
    }

    if (plan == _ApplyPlan.bypassOnly) {
      return updateTunBypassProcesses(
        candidate.tunBypassProcesses,
        weGame: candidate.tunBypassWeGame,
      );
    }

    if (plan == _ApplyPlan.dnsOnly && allowLiveDns) {
      final result = _service.setTunDnsServer(candidate.tunDnsServer);
      if (result == ProxyResult.ok) {
        _config = candidate;
        await _saveConfig();
        _safeNotifyListeners();
        return true;
      }
      // Older native libraries return alreadyRunning while the proxy is active;
      // fall through to the clean stop/start path so the change still applies.
      if (result != ProxyResult.alreadyRunning) {
        _lastError = _service.lastError ?? ProxyResult.message(result);
        _safeNotifyListeners();
        return false;
      }
    }

    _isProxyTransitioning = true;
    _lastError = null;
    _safeNotifyListeners();
    Future<void> startConfigured(ProxyConfigModel config) async {
      final started = await _startService(config);
      if (started != ProxyResult.ok) {
        throw StateError(_service.lastError ?? ProxyResult.message(started));
      }
      if (wasTunRunning && !BuildCapabilities.usesPacketTunnel) {
        final capture = await _startConfiguredTun(config);
        if (capture != ProxyResult.ok) {
          throw StateError(_service.lastError ?? ProxyResult.message(capture));
        }
      }
    }

    try {
      final stopped = await _service.stop();
      if (stopped != ProxyResult.ok && stopped != ProxyResult.notRunning) {
        _lastError = _service.lastError ?? ProxyResult.message(stopped);
        return false;
      }
      try {
        await startConfigured(candidate);
      } catch (error) {
        final failure = error.toString();
        try {
          final cleaned = await _service.stop();
          if (cleaned != ProxyResult.ok && cleaned != ProxyResult.notRunning) {
            throw StateError(
              _service.lastError ?? ProxyResult.message(cleaned),
            );
          }
          await startConfigured(previous);
          _lastError = appStrings.configurationRestoredAfterFailure(failure);
        } catch (rollbackError) {
          _lastError = appStrings.configurationRollbackFailed(
            failure,
            rollbackError.toString(),
          );
        }
        return false;
      }
      _config = candidate.copyWith(tunEnabled: wasTunRunning);
      if (candidate.serverHost != previous.serverHost ||
          candidate.serverPort != previous.serverPort) {
        _currentNodeId = null;
      }
      _followConfiguredCarrier(previous);
      await _saveConfig();
      return true;
    } catch (error) {
      _lastError = error.toString();
      return false;
    } finally {
      _setRunning(_service.isRunning);
      _isTunRunning = _service.isTunRunning;
      _isProxyTransitioning = false;
      _safeNotifyListeners();
    }
  }

  bool _isValidPort(int port) => port >= 1 && port <= 65535;

  /// A server configured over the other carrier is a choice of carrier, so
  /// the node map follows it.
  void _followConfiguredCarrier(ProxyConfigModel previous) {
    final before = UpstreamEndpoint.tryFromHost(
      previous.serverHost,
      previous.serverPort,
    )?.transport;
    final after = currentCarrier;
    if (after == null || after == before) return;
    _nodeCatalogPreferences = _nodeCatalogPreferences.copyWith(carrier: after);
    _scheduleNodeCatalogSave();
  }

  /// The branch [applyConfig] takes, and what [applyImpactOf] reports.
  _ApplyPlan _applyPlan(ProxyConfigModel previous, ProxyConfigModel candidate) {
    bool sameExcept(List<String> keys) {
      final before = previous.toJson();
      final after = candidate.toJson();
      for (final key in keys) {
        before.remove(key);
        after.remove(key);
      }
      return jsonEncode(before) == jsonEncode(after);
    }

    if (sameExcept(const [])) return _ApplyPlan.unchanged;
    if (!_isRunning && !_isTunRunning) return _ApplyPlan.save;
    if (_isRunning &&
        sameExcept(const ['serverHost', 'serverPort']) &&
        _keepsCapture(previous, candidate.serverHost, candidate.serverPort)) {
      return _ApplyPlan.switchUpstream;
    }
    if (sameExcept(const ['tunBypassProcesses', 'tunBypassWeGame'])) {
      return _ApplyPlan.bypassOnly;
    }
    if (sameExcept(const ['tunDnsServer']) &&
        _service.supportsLiveTunDnsSwitch) {
      return _ApplyPlan.dnsOnly;
    }
    return _ApplyPlan.restart;
  }

  /// Whether running TUN capture survives a move from [previous]'s endpoint.
  /// Its routes exclude the server host; Windows and Apple's packet provider
  /// update them in place, elsewhere only the same host keeps them valid.
  bool _keepsCapture(ProxyConfigModel previous, String host, int port) {
    if (!_isTunRunning || _service.supportsLiveTunSwitch) return true;
    final from = UpstreamEndpoint.tryFromHost(
      previous.serverHost,
      previous.serverPort,
    );
    final to = UpstreamEndpoint.tryFromHost(host, port);
    return from != null && to != null && from.host == to.host;
  }

  /// What applying [draft] would do to the running proxy right now.
  SwitchImpact applyImpactOf(ProxyConfigModel draft) {
    final candidate = _supportedConfig(draft);
    if (UpstreamEndpoint.tryFromHost(
          candidate.serverHost,
          candidate.serverPort,
        ) ==
        null) {
      return SwitchImpact.none;
    }
    return switch (_applyPlan(_config, candidate)) {
      _ApplyPlan.unchanged || _ApplyPlan.save => SwitchImpact.none,
      _ApplyPlan.bypassOnly || _ApplyPlan.dnsOnly => SwitchImpact.none,
      _ApplyPlan.switchUpstream => SwitchImpact.newSessions,
      _ApplyPlan.restart => SwitchImpact.reconnects,
    };
  }

  /// What selecting [node] over [carrier], by default the one [carrierFor]
  /// picks, would do to the running proxy right now.
  SwitchImpact switchImpactOf(NodeInfo node, [UpstreamTransport? carrier]) {
    carrier ??= carrierFor(node);
    final endpoint = endpointOf(node, carrier);
    if (!_isRunning || endpoint == null || isInUse(node, carrier)) {
      return SwitchImpact.none;
    }
    if (_keepsCapture(_config, endpoint.qualifiedHost, endpoint.port)) {
      return SwitchImpact.newSessions;
    }
    return _isTunRunning && !BuildCapabilities.usesPacketTunnel
        ? SwitchImpact.restartsTun
        : SwitchImpact.reconnects;
  }

  ProxyConfigModel _supportedConfig(ProxyConfigModel config) =>
      BuildCapabilities.usesPacketTunnel
      ? config.copyWith(
          setSystemProxy: false,
          allowLan: false,
          udpDirectFallback: false,
          autoProxy: BuildCapabilities.isMacAppStore ? false : config.autoProxy,
          reverseGeo: BuildCapabilities.isMacAppStore
              ? false
              : config.reverseGeo,
          tunBypassProcesses: const [],
          tunBypassWeGame: false,
        )
      : config;

  Future<bool> start({bool localOnly = false}) async {
    if (_isDisposed) return false;
    if (localOnly &&
        (!BuildCapabilities.supportsLocalOnly ||
            _isRunning ||
            _service.isRunning)) {
      return false;
    }
    if (_isProxyTransitioning) {
      _lastError = appStrings.proxyOperationIsAlreadyInProgress;
      _safeNotifyListeners();
      return false;
    }
    if (_isTunBusy) {
      _lastError = appStrings.waitForTunSetupToFinish;
      _safeNotifyListeners();
      return false;
    }

    // Recover a stale UI snapshot without restarting a healthy native session.
    if (!_isRunning && _service.isRunning) {
      _reconcileConnection();
      return true;
    }

    // Stop first if already running to apply new config
    if (_isRunning) {
      if (!await stop()) {
        return false;
      }
      if (_isDisposed || _isProxyTransitioning) return false;
    }

    _isProxyTransitioning = true;
    _lastError = null;
    _safeNotifyListeners();

    try {
      _config = _supportedConfig(_config);
      if (_config.serverHost.isEmpty) {
        _lastError = appStrings.serverHostIsRequired;
        return false;
      }
      if (!_isValidPort(_config.serverPort)) {
        _lastError = appStrings.serverPortMustBeBetweenAnd;
        return false;
      }
      if (!_isValidPort(_config.localPort)) {
        _lastError = appStrings.localPortMustBeBetweenAnd;
        return false;
      }

      if (!localOnly && !BuildCapabilities.usesPacketTunnel) {
        final error = await _restoreCatalogueAccess();
        if (error != null) {
          _lastError = accessError(appStrings, error);
          return false;
        }
      }
      _localOnly = localOnly;
      final result = await _startService(_config);

      if (result == ProxyResult.ok) {
        _setRunning(true);
        if (BuildCapabilities.usesPacketTunnel) {
          _isTunRunning = _service.isTunRunning;
        }
        return true;
      }

      _lastError = _service.lastError ?? ProxyResult.message(result);
      return false;
    } catch (error) {
      _lastError = appStrings.failedToStartProxy((error).toString());
      return false;
    } finally {
      _isProxyTransitioning = false;
      _safeNotifyListeners();
    }
  }

  Future<int> _startService(ProxyConfigModel config) {
    return _service.start(
      serverHost: config.serverHost,
      serverPort: config.serverPort,
      localPort: config.localPort,
      allowLan: !_localOnly && config.allowLan,
      localOnly: _localOnly,
      sessionKey: config.sessionKey,
      autoProxy: config.autoProxy,
      udpEnabled: config.udpEnabled,
      udpDirectFallback: config.udpDirectFallback,
      tunFakeIp: config.tunFakeIp,
      tunDnsServer: config.tunDnsServer,
      tunEnabled: false,
      tunBypassProcesses: config.effectiveTunBypassProcesses,
      reverseGeo: config.reverseGeo,
      secureTransport: config.secureTransport,
      setSystemProxy: !_localOnly && config.setSystemProxy,
    );
  }

  /// Retrieve process candidates and the executable that native code protects
  /// from removal. Process enumeration is only exposed by the Windows UI.
  Future<({List<TunProcessInfo> processes, String? selfProcess})>
  getTunProcessOptions() async {
    return (
      processes: await _service.listTunProcessDetails(),
      selfProcess: _service.tunSelfProcess,
    );
  }

  /// Persist and apply exclusions to the running listener and TUN session.
  Future<bool> updateTunBypassProcesses(
    List<String> processes, {
    bool? weGame,
  }) async {
    if (_isDisposed || _isProxyTransitioning || _isTunBusy) return false;
    final candidate = _config.copyWith(
      tunBypassProcesses: processes,
      tunBypassWeGame: weGame,
    );
    if (_isRunning || _isTunRunning) {
      final result = _service.setTunBypassProcesses(
        candidate.effectiveTunBypassProcesses,
      );
      if (result != ProxyResult.ok) {
        _lastError = _service.lastError ?? ProxyResult.message(result);
        _safeNotifyListeners();
        return false;
      }
    }
    _config = candidate;
    await _saveConfig();
    _safeNotifyListeners();
    return true;
  }

  /// Persist and apply a new TUN DNS resolver (`''` restores the default
  /// sequential fallback chain). Switches in place when supported by the native
  /// runtime, and falls back to reconnecting when running on an older native
  /// library or system packet tunnel.
  Future<bool> updateTunDnsServer(String server) async {
    if (_isDisposed) return false;
    if (_isProxyTransitioning || _isTunBusy) {
      _lastError = appStrings.proxyOperationIsAlreadyInProgress;
      _safeNotifyListeners();
      return false;
    }
    final trimmed = server.trim();
    if (trimmed.isNotEmpty && InternetAddress.tryParse(trimmed) == null) {
      _lastError = appStrings.invalidTunDnsServer;
      _safeNotifyListeners();
      return false;
    }
    if (trimmed == _config.tunDnsServer) return true;
    final candidate = _config.copyWith(tunDnsServer: trimmed);
    if (!_isRunning && !_isTunRunning) {
      _lastError = null;
      _config = candidate;
      await _saveConfig();
      _safeNotifyListeners();
      return true;
    }
    if (_service.supportsLiveTunDnsSwitch) {
      final result = _service.setTunDnsServer(trimmed);
      if (result == ProxyResult.ok) {
        _lastError = null;
        _config = candidate;
        await _saveConfig();
        _safeNotifyListeners();
        return true;
      }
      if (result != ProxyResult.alreadyRunning) {
        _lastError = _service.lastError ?? ProxyResult.message(result);
        _safeNotifyListeners();
        return false;
      }
    }
    return _applyConfig(candidate, allowLiveDns: false);
  }

  Future<List<AndroidVpnApplication>> listAndroidVpnApplications({
    bool forceRefresh = false,
  }) {
    return _service.listAndroidVpnApplications(forceRefresh: forceRefresh);
  }

  /// Persist Android's package policy. An active VPN interface must be
  /// recreated because VpnService application rules are immutable after
  /// `Builder.establish()`.
  Future<bool> updateAndroidVpnPolicy(
    AndroidVpnRoutingMode mode,
    List<String> packages,
  ) async {
    if (_isDisposed || !Platform.isAndroid) return false;
    if (_isProxyTransitioning || _isTunBusy) {
      _lastError = appStrings.proxyOperationIsAlreadyInProgress;
      _safeNotifyListeners();
      return false;
    }
    if (mode == AndroidVpnRoutingMode.include && packages.isEmpty) {
      _lastError = appStrings.selectAtLeastOneApplicationForVpnOnlyMode;
      _safeNotifyListeners();
      return false;
    }

    final previous = _config;
    final updated = _config.copyWith(
      androidVpnRoutingMode: mode,
      androidVpnPackages: packages,
    );
    if (!_isTunRunning) {
      _config = updated;
      await _saveConfig();
      _safeNotifyListeners();
      return true;
    }
    if (_isTunBusy) return false;

    _isTunBusy = true;
    _lastError = null;
    _safeNotifyListeners();
    try {
      final stopResult = await _stopConfiguredTun();
      if (stopResult != ProxyResult.ok &&
          stopResult != ProxyResult.notRunning) {
        _lastError = _service.lastError ?? ProxyResult.message(stopResult);
        return false;
      }

      _config = updated;
      final startResult = await _startConfiguredTun();
      if (startResult == ProxyResult.ok) {
        _isTunRunning = true;
        _config = updated.copyWith(tunEnabled: true);
        await _saveConfig();
        return true;
      }

      final updateError =
          _service.lastError ?? ProxyResult.message(startResult);
      _config = previous;
      final restoreResult = await _startConfiguredTun();
      if (restoreResult == ProxyResult.ok) {
        _isTunRunning = true;
        _lastError = appStrings.previousApplicationPolicyWasRestored(
          (updateError).toString(),
        );
      } else {
        _isTunRunning = false;
        _config = previous.copyWith(tunEnabled: false);
        _lastError = appStrings.previousApplicationPolicyCouldNotBeRestored(
          (updateError).toString(),
          (_service.lastError ?? ProxyResult.message(restoreResult)).toString(),
        );
      }
      await _saveConfig();
      return false;
    } finally {
      _isTunBusy = false;
      _safeNotifyListeners();
    }
  }

  Future<int> _startConfiguredTun([ProxyConfigModel? config]) {
    config ??= _config;
    if (Platform.isAndroid) {
      return _service.startAndroidTun(
        mode: config.androidVpnRoutingMode.wireName,
        packages: config.androidVpnPackages,
      );
    }
    return _service.startTun(config.effectiveTunBypassProcesses);
  }

  Future<int> _stopConfiguredTun() {
    return Platform.isAndroid ? _service.stopAndroidTun() : _service.stopTun();
  }

  /// Enable or disable TUN without tearing down the local proxy listener.
  ///
  /// Returns `null` when an unelevated Windows instance successfully launched
  /// its elevated replacement. The caller should then close the old window.
  Future<bool?> setTunEnabled(bool enabled) async {
    if (_isDisposed || _isProxyTransitioning) return false;
    if (BuildCapabilities.usesPacketTunnel) return enabled ? start() : stop();
    if (_isTunBusy) return false;
    if (enabled == _isTunRunning) return true;
    if (enabled && isLocalOnly) {
      _lastError = appStrings.stopLocalOnlyBeforeTun;
      return false;
    }
    if (enabled && !_isRunning) {
      _lastError = appStrings.startTheLocalProxyBeforeEnablingTunMode;
      _safeNotifyListeners();
      return false;
    }

    _isTunBusy = true;
    _lastError = null;
    _safeNotifyListeners();
    try {
      if (enabled && Platform.isWindows && !_service.isElevated) {
        _config = _config.copyWith(tunEnabled: true);
        await _saveConfig();
        if (_isDisposed) return false;
        final result = _service.relaunchElevatedForTun();
        if (result == ProxyResult.ok) {
          return null;
        }
        _config = _config.copyWith(tunEnabled: false);
        await _saveConfig();
        _lastError =
            appStrings.administratorPermissionWasNotGrantedTunModeWasNot;
        return false;
      }

      final result = enabled
          ? await _startConfiguredTun()
          : await _stopConfiguredTun();
      if (result != ProxyResult.ok &&
          !(result == ProxyResult.notRunning && !enabled)) {
        _lastError = _service.lastError ?? ProxyResult.message(result);
        return false;
      }
      _isTunRunning = enabled;
      _config = _config.copyWith(tunEnabled: enabled);
      await _saveConfig();
      return true;
    } finally {
      _isTunBusy = false;
      _safeNotifyListeners();
    }
  }

  /// Release the local port after the elevated replacement has been accepted.
  /// Keep `tunEnabled` persisted so the new process knows to complete TUN setup.
  ///
  /// Await the native listener and system-proxy guard before exiting. A fixed
  /// delay cannot guarantee their teardown has finished on a busy machine.
  Future<bool> stopForElevationHandoff() async {
    if (_isDisposed || _isProxyTransitioning || _isTunBusy) return false;
    _isProxyTransitioning = true;
    _safeNotifyListeners();
    try {
      final result = await _service.stop();
      if (result != ProxyResult.ok && result != ProxyResult.notRunning) {
        _lastError = _service.lastError ?? ProxyResult.message(result);
        return false;
      }
      _setRunning(false);
      _isTunRunning = false;
      return true;
    } finally {
      _isProxyTransitioning = false;
      _safeNotifyListeners();
    }
  }

  /// Stop the proxy and any TUN session it owns.
  ///
  /// Completes only after native teardown has restored the system routes and
  /// DNS, so a caller that exits the process afterwards cannot cut that short.
  Future<bool> stop({bool restoreSystemSettings = false}) async {
    if (_isDisposed) return false;
    if (_isProxyTransitioning) {
      _lastError = appStrings.proxyOperationIsAlreadyInProgress;
      _safeNotifyListeners();
      return false;
    }
    if (_isTunBusy) return false;
    // Native cleanup may still be pending after startup failed, even when
    // neither running snapshot is true. Always let the owning service stop it.

    _isProxyTransitioning = true;
    _lastError = null;
    _safeNotifyListeners();

    try {
      // `proxy_stop` cancels the TUN child token before the local listener
      // token, so no separate blocking FFI call is needed on whole-proxy
      // shutdown.
      final result = await _service.stop();
      if (result == ProxyResult.ok || result == ProxyResult.notRunning) {
        _setRunning(false);
        _isTunRunning = false;
        _localOnly = false;
        if (_config.tunEnabled) {
          _config = _config.copyWith(tunEnabled: false);
          await _saveConfig();
        }
        if (restoreSystemSettings && BuildCapabilities.supportsLocalOnly) {
          await _service.restoreSystemSettings();
        }
        return true;
      } else {
        _lastError = _service.lastError ?? ProxyResult.message(result);
        return false;
      }
    } catch (error) {
      _lastError = error.toString();
      return false;
    } finally {
      _isProxyTransitioning = false;
      _safeNotifyListeners();
    }
  }

  void clearLogs() {
    _logs.clear();
    _filteredLogs = null;
    if (!_isDisposed) logRevision.value++;
    _safeNotifyListeners();
  }

  void setMinLogLevel(int level) {
    _minLogLevel = LogLevel.normalize(level);
    _filteredLogs = null;
    // Disk diagnostics retain INFO even while the view only shows errors.
    _service.setLogLevel(_minLogLevel.clamp(0, 2));
    if (!_isDisposed) logRevision.value++;
    _safeNotifyListeners();
  }

  Future<void> startSubscriptionService({int port = 8080}) async {
    if (BuildCapabilities.usesPacketTunnel) {
      throw UnsupportedError(
        'LAN configuration sharing is unavailable with a system packet tunnel.',
      );
    }
    if (_subscriptionServiceRunning || _subscriptionServiceBusy) return;
    if (!_isValidPort(port)) {
      throw ArgumentError.value(port, 'port', appStrings.portMustBeBetweenAnd);
    }

    _subscriptionServiceBusy = true;
    _safeNotifyListeners();

    _subscriptionService = SubscriptionService();
    try {
      await _subscriptionService!.start(_config, port);
      _subscriptionServiceRunning = true;
      _subscriptionServicePort = port;
      _clashUrl = await _subscriptionService!.getClashUrl();
      _shadowrocketUrl = await _subscriptionService!.getShadowrocketUrl();
    } catch (_) {
      await _subscriptionService?.stop();
      _subscriptionService = null;
      _subscriptionServiceRunning = false;
      _clashUrl = null;
      _shadowrocketUrl = null;
      rethrow;
    } finally {
      _subscriptionServiceBusy = false;
      _safeNotifyListeners();
    }
  }

  Future<void> stopSubscriptionService() async {
    if (_subscriptionServiceBusy) return;

    _subscriptionServiceBusy = true;
    _safeNotifyListeners();

    try {
      await _subscriptionService?.stop();
      _subscriptionService = null;
      _subscriptionServiceRunning = false;
      _clashUrl = null;
      _shadowrocketUrl = null;
    } finally {
      _subscriptionServiceBusy = false;
      _safeNotifyListeners();
    }
  }

  /// The configured server, or null while it does not parse.
  UpstreamEndpoint? get configuredEndpoint =>
      UpstreamEndpoint.tryFromHost(_config.serverHost, _config.serverPort);

  /// The carrier the configured server is reached over.
  UpstreamTransport? get currentCarrier => configuredEndpoint?.transport;

  /// Whether [node] is the server the proxy is configured to use, over
  /// either carrier.
  ///
  /// The configured host must be the node's, and its port one the node
  /// serves the configured carrier on. A host no other catalogue node shares
  /// identifies the node by itself, so a QUIC endpoint that is not known yet
  /// still finds it. The node id chosen in this session disambiguates nodes
  /// sharing an address; after a restart the address alone identifies the
  /// node, so the dashboard and the galaxy keep showing which node traffic
  /// goes through.
  bool isCurrentNode(NodeInfo node) {
    final current = configuredEndpoint;
    final endpoint = node.endpoint;
    if (current == null ||
        endpoint == null ||
        !_sameHost(current.host, endpoint.host)) {
      return false;
    }
    final currentId = _currentNodeId;
    if (currentId != null) return currentId == node.nodeId;
    if (endpointOf(node, current.transport)?.port == current.port) return true;
    return _nodes.where((other) {
          final host = other.endpoint?.host;
          return host != null && _sameHost(host, current.host);
        }).length ==
        1;
  }

  static bool _sameHost(String a, String b) =>
      a.toLowerCase() == b.toLowerCase();

  /// Whether the proxy is configured to reach [node] over [carrier], by
  /// default the one [carrierFor] picks: exactly that endpoint, so another
  /// carrier, or a QUIC port the node does not report, is not in use.
  bool isInUse(NodeInfo node, [UpstreamTransport? carrier]) {
    final current = configuredEndpoint;
    final endpoint = endpointOf(node, carrier ?? carrierFor(node));
    return current != null &&
        endpoint != null &&
        isCurrentNode(node) &&
        current.transport == endpoint.transport &&
        current.port == endpoint.port;
  }

  /// The carrier the node map tests and connects over, and shows results
  /// for, where a node serves both. Until one is chosen, the configured
  /// server's.
  UpstreamTransport get preferredCarrier =>
      _nodeCatalogPreferences.carrier ??
      currentCarrier ??
      UpstreamTransport.tcp;

  void setPreferredCarrier(UpstreamTransport carrier) {
    if (_nodeCatalogPreferences.carrier == carrier) return;
    _nodeCatalogPreferences = _nodeCatalogPreferences.copyWith(
      carrier: carrier,
    );
    _scheduleNodeCatalogSave();
    _safeNotifyListeners();
  }

  /// Whether [node] can be reached over either carrier: a TCP address on a
  /// node that also reported a QUIC endpoint.
  bool servesBothCarriers(NodeInfo node) =>
      node.carrier == UpstreamTransport.tcp && quicSupportOf(node).isAvailable;

  /// The carrier [node] is tested and connected over from the node map:
  /// [preferredCarrier] where it serves both, its own otherwise.
  UpstreamTransport carrierFor(NodeInfo node) =>
      servesBothCarriers(node) ? preferredCarrier : node.carrier;

  /// The port the catalogue says [host] serves [carrier] on, when exactly
  /// one node there says so; null otherwise.
  int? catalogPortFor(String host, UpstreamTransport carrier) {
    final ports = {
      for (final node in _nodes)
        if (node.endpoint case final endpoint?
            when _sameHost(endpoint.host, host))
          endpointOf(node, carrier)?.port,
    };
    return ports.length == 1 ? ports.single : null;
  }

  // Update nodes server config
  void updateNodesServerConfig({String? host, int? port, String? sessionKey}) {
    if (sessionKey != null && sessionKey != nodesSessionKey) {
      _socks5Links.clear();
      _forgetQuicSupport();
    }
    _nodeCatalogPreferences = _nodeCatalogPreferences.copyWith(
      serverHost: host,
      serverPort: port,
      sessionKey: sessionKey,
    );
    _scheduleNodeCatalogSave();
    _safeNotifyListeners();
  }

  void setSortNodesByLatency(bool enabled) {
    if (_nodeCatalogPreferences.sortByLatency == enabled) return;
    _nodeCatalogPreferences = _nodeCatalogPreferences.copyWith(
      sortByLatency: enabled,
    );
    _scheduleNodeCatalogSave();
    _safeNotifyListeners();
  }

  // Fetch nodes from server
  Future<void> fetchNodes() async {
    if (nodesServerHost.isEmpty) {
      _nodesError = appStrings.pleaseEnterServerHost;
      _safeNotifyListeners();
      return;
    }
    if (!_isValidPort(nodesServerPort)) {
      _nodesError = appStrings.serverPortMustBeBetweenAnd;
      _safeNotifyListeners();
      return;
    }

    _nodeCatalogSaveTimer?.cancel();
    await _saveNodeCatalogPreferences();

    _isLoadingNodes = true;
    _nodesError = null;
    _groupsError = null;
    // Administrators enable, disable and rotate links at any time.
    _socks5Links.clear();
    _forgetQuicSupport();
    _safeNotifyListeners();

    try {
      final nodesFuture = _service.getServerNodes(
        serverHost: nodesServerHost,
        serverPort: nodesServerPort,
        sessionKey: nodesSessionKey?.isEmpty ?? true ? null : nodesSessionKey,
      );

      final groupsFuture = _service.getServerGroups(
        serverHost: nodesServerHost,
        serverPort: nodesServerPort,
        sessionKey: nodesSessionKey?.isEmpty ?? true ? null : nodesSessionKey,
      );

      try {
        _nodes = await nodesFuture;
        for (final node in _nodes) {
          node.latencyMs = _nodeCatalogPreferences.latencyFor(node);
        }
        // Cache the catalogue so the next visit to the nodes page starts from
        // the last known servers instead of an empty list.
        _nodeCatalogPreferences = _nodeCatalogPreferences.withCatalog(
          _nodes,
          DateTime.now(),
        );
        _nodesError = null;
      } catch (e) {
        _nodesError = e.toString();
        _nodes = [];
      }

      try {
        _groups = await groupsFuture;
        _groupsError = null;
      } catch (e) {
        _groupsError = e.toString();
        _groups = [];
      }
    } finally {
      _isLoadingNodes = false;
      _safeNotifyListeners();
    }
    unawaited(lookUpQuicSupport());
  }

  /// [node]'s last result over [carrier], by default the one [carrierFor]
  /// picks.
  NodeVerification? verificationFor(
    NodeInfo node, [
    UpstreamTransport? carrier,
  ]) => _nodeCatalogPreferences.verificationFor(
    node,
    carrier ?? carrierFor(node),
  );

  /// The node's SOCKS5 link, when it has reported one.
  Socks5Link? socks5LinkFor(NodeInfo node) => _socks5Links[node.storageKey];

  /// Whether [node] has answered since the last catalogue refresh.
  bool hasSocks5Answer(NodeInfo node) =>
      _socks5Links.containsKey(node.storageKey);

  /// Ask [node] for its SOCKS5 link, once per catalogue refresh. A node that
  /// cannot answer, including one older than the feature, has none until the
  /// catalogue is refreshed.
  Future<void> lookUpSocks5Link(NodeInfo node) async {
    final key = node.storageKey;
    if (_socks5Links.containsKey(key) || !_socks5Lookups.add(key)) return;
    Socks5Link? link;
    try {
      link = await _service.getSocks5Link(
        serverHost: node.host,
        serverPort: node.port,
        sessionKey: nodesSessionKey?.isEmpty ?? true ? null : nodesSessionKey,
      );
    } catch (_) {
      // Unreachable, malformed, or not supported: nothing to show.
    } finally {
      _socks5Lookups.remove(key);
    }
    _socks5Links[key] = link;
    _safeNotifyListeners();
  }

  void _forgetQuicSupport() {
    _quicSupport.clear();
    _quicAsked = false;
    _quicGeneration++;
  }

  /// Whether [node] serves QUIC. A catalogue address that is already
  /// `quic://` does by definition; any other is as the node last answered.
  QuicSupport quicSupportOf(NodeInfo node) {
    if (node.endpoint case final endpoint? when endpoint.isQuic) {
      return QuicSupport.at(endpoint.port);
    }
    return _quicSupport[node.storageKey] ?? QuicSupport.unknown;
  }

  /// Whether the catalogue has been asked about QUIC since it was loaded.
  bool get hasAskedQuicSupport => _quicAsked;

  /// Ask every node for its QUIC endpoint in one batch, once per catalogue
  /// load. Nodes addressed over QUIC are not asked. Every node stays unknown
  /// when the batch cannot run, as with a native library older than it.
  Future<void> lookUpQuicSupport() async {
    if (_quicAsked || _nodes.isEmpty) return;
    _quicAsked = true;
    final asked = [
      for (final node in _nodes)
        if (node.endpoint case final endpoint? when !endpoint.isQuic) node,
    ];
    if (asked.isNotEmpty) await _askQuic(asked, timeoutMs: 5000);
  }

  /// A catalogue batch may still be waiting on unrelated nodes when the
  /// user picks one. Ask only the selected address before saving its ports.
  Future<void> confirmQuicSupport(NodeInfo node) async {
    if (quicSupportOf(node).known || !_nodes.contains(node)) return;
    await _askQuic([node], timeoutMs: 2000);
  }

  Future<void> _askQuic(List<NodeInfo> asked, {required int timeoutMs}) async {
    final generation = _quicGeneration;
    final List<QuicSupport> answers;
    try {
      answers = await _service.getQuicEndpoints(
        [for (final node in asked) (host: node.host, port: node.port)],
        sessionKey: nodesSessionKey?.isEmpty ?? true ? null : nodesSessionKey,
        timeoutMs: timeoutMs,
      );
    } catch (_) {
      return;
    }
    if (generation != _quicGeneration ||
        _isDisposed ||
        answers.length != asked.length) {
      return;
    }
    for (var i = 0; i < asked.length; i++) {
      final key = asked[i].storageKey;
      if (answers[i].known || _quicSupport[key] == null) {
        _quicSupport[key] = answers[i];
      }
    }
    _safeNotifyListeners();
  }

  /// Where [node] is reached over [carrier]: its own address over its own
  /// carrier, its reported QUIC endpoint over QUIC. Null when it has none —
  /// a `quic://` entry has no TCP address — or its address does not parse.
  UpstreamEndpoint? endpointOf(NodeInfo node, UpstreamTransport carrier) {
    final endpoint = node.endpoint;
    if (endpoint == null) return null;
    if (carrier == endpoint.transport) return endpoint;
    if (carrier == UpstreamTransport.tcp) return null;
    final port = quicSupportOf(node).port;
    return port == null
        ? null
        : UpstreamEndpoint(endpoint.host, port, UpstreamTransport.quic);
  }

  /// Every endpoint [node] is known to serve, TCP first.
  List<UpstreamEndpoint> endpointsOf(NodeInfo node) => [
    for (final carrier in UpstreamTransport.values) ?endpointOf(node, carrier),
  ];

  /// The country to show for a node: what its traffic actually says, over
  /// the carrier shown first, falling back to what the catalogue claims.
  String effectiveCountry(NodeInfo node, [UpstreamTransport? selected]) {
    final shown = selected ?? carrierFor(node);
    final other = shown == UpstreamTransport.tcp
        ? UpstreamTransport.quic
        : UpstreamTransport.tcp;
    for (final carrier in [shown, other]) {
      final verification = verificationFor(node, carrier);
      if (verification != null &&
          verification.isVerified &&
          verification.countryCode.isNotEmpty) {
        return verification.countryCode;
      }
    }
    return node.country;
  }

  static String _testKey(NodeInfo node, UpstreamTransport carrier) =>
      '${node.storageKey}\u0000${carrier.name}';

  /// Whether [node] is under test over [carrier], by default the one
  /// [carrierFor] picks.
  bool isVerifyingNode(NodeInfo node, [UpstreamTransport? carrier]) =>
      _verifyingNodes.contains(_testKey(node, carrier ?? carrierFor(node)));

  /// How [node] answered over [carrier], by default the one [carrierFor]
  /// picks. A latency remembered from an earlier build is its own address's.
  NodeHealth healthOf(NodeInfo node, [UpstreamTransport? carrier]) {
    carrier ??= carrierFor(node);
    return nodeHealthOf(
      testing: isVerifyingNode(node, carrier),
      verification: verificationFor(node, carrier),
      latencyMs: carrier == node.carrier ? node.latencyMs : null,
    );
  }

  /// [node]'s last latency over [carrier], by default the one [carrierFor]
  /// picks.
  int? latencyOf(NodeInfo node, [UpstreamTransport? carrier]) {
    carrier ??= carrierFor(node);
    return verificationFor(node, carrier)?.latencyMs ??
        (carrier == node.carrier ? node.latencyMs : null);
  }

  /// How long answers wait so they are shown together.
  ///
  /// Dead nodes time out together, and each separate update rebuilds every
  /// screen that shows the catalogue and lays the galaxy out again.
  static const Duration verificationBatchWindow = Duration(milliseconds: 150);

  /// Test one node; see [verifyNodes]. Null when it is already under test,
  /// or has no endpoint for [carrier].
  Future<NodeVerification?> verifyNode(
    NodeInfo node, {
    UpstreamTransport? carrier,
  }) async => (await verifyNodes([node], carrier: carrier)).single;

  /// Test [nodes]: how long a real round trip through each takes, and where
  /// that traffic leaves from.
  ///
  /// One request answers both, because both need the same thing — bytes that
  /// actually travelled through the node.
  ///
  /// A TCP handshake answers neither. With TUN capturing, every address except
  /// the current upstream is intercepted, and the local user-space stack
  /// replies to the SYN itself, so a connect returns in under a millisecond
  /// whether the node is alive or dead. The catalogue's country is a claim for
  /// the same reason: it is where the server registered, not where its traffic
  /// leaves from.
  ///
  /// All of them enter the testing state in one update. Answers that arrive
  /// within [verificationBatchWindow] of each other are applied as one more,
  /// and the catalogue is persisted when the last arrives — including
  /// failures, because "this node did not answer" is worth remembering too.
  ///
  /// Each node is tested over [carrier], by default the one [carrierFor]
  /// picks for it, and the answer is kept with that carrier's, so a QUIC
  /// test never replaces a TCP result. Over an explicit [carrier], a node
  /// without an endpoint for it is skipped and keeps what it had: lacking
  /// QUIC says nothing about whether it works.
  ///
  /// Returns each node's answer in order; null for a node that was already
  /// under test or was skipped. [onProgress] reports how many have answered.
  Future<List<NodeVerification?>> verifyNodes(
    List<NodeInfo> nodes, {
    UpstreamTransport? carrier,
    void Function(int answered, int total)? onProgress,
  }) async {
    final results = List<NodeVerification?>.filled(nodes.length, null);
    final carriers = [for (final node in nodes) carrier ?? carrierFor(node)];
    final endpoints = [
      for (var i = 0; i < nodes.length; i++) endpointOf(nodes[i], carriers[i]),
    ];
    final testing = [
      for (var i = 0; i < nodes.length; i++)
        // An address that does not parse is tested, and fails, as before.
        if ((endpoints[i] != null || nodes[i].endpoint == null) &&
            _verifyingNodes.add(_testKey(nodes[i], carriers[i])))
          i,
    ];
    if (testing.isEmpty) return results;
    _safeNotifyListeners();

    final pending = <(NodeInfo, NodeVerification)>[];
    var answered = 0;
    Timer? flush;
    void apply() {
      flush?.cancel();
      flush = null;
      if (pending.isEmpty) return;
      _nodeCatalogPreferences = _nodeCatalogPreferences.withResults(pending);
      for (final (node, verification) in pending) {
        if (verification.isVerified &&
            verification.latencyMs != null &&
            verification.carrier == node.carrier) {
          node.latencyMs = verification.latencyMs;
        }
        _verifyingNodes.remove(_testKey(node, verification.carrier));
      }
      answered += pending.length;
      pending.clear();
      onProgress?.call(answered, testing.length);
      _scheduleNodeCatalogSave();
      _safeNotifyListeners();
    }

    void record(int index, NodeVerification verification) {
      results[index] = verification;
      pending.add((nodes[index], verification));
      flush ??= Timer(verificationBatchWindow, apply);
    }

    NodeVerification unreachable(int index, String error) => NodeVerification(
      status: NodeVerificationStatus.unreachable,
      checkedAt: DateTime.now(),
      error: error,
      carrier: carriers[index],
    );

    final probed = <int>[];
    final targets = <NodeProbeTarget>[];
    for (final index in testing) {
      final endpoint = endpoints[index];
      if (endpoint == null) {
        record(index, unreachable(index, _addressError(nodes[index])));
        continue;
      }
      targets.add((host: endpoint.qualifiedHost, port: endpoint.port));
      probed.add(index);
    }

    String? failure;
    try {
      await for (final (target, probe) in _service.probeNodes(
        targets,
        secureTransport: _config.secureTransport,
      )) {
        record(
          probed[target],
          NodeVerification(
            status: probe.success
                ? NodeVerificationStatus.verified
                : NodeVerificationStatus.unreachable,
            checkedAt: DateTime.now(),
            countryCode: probe.countryCode,
            egressIp: probe.egressIp,
            latencyMs: probe.latencyMs,
            error: probe.error,
            carrier: carriers[probed[target]],
          ),
        );
      }
    } catch (error) {
      failure = error.toString();
    }
    // Every node answers once; any left over means the batch broke off.
    for (final index in probed) {
      if (results[index] == null) {
        record(
          index,
          unreachable(index, failure ?? appStrings.nodeVerificationFailed),
        );
      }
    }
    apply();
    _nodeCatalogSaveTimer?.cancel();
    await _saveNodeCatalogPreferences();
    return results;
  }

  /// Why [node]'s catalogue address does not parse.
  String _addressError(NodeInfo node) {
    try {
      UpstreamEndpoint.parse(node.addr);
      return appStrings.nodeVerificationFailed;
    } on FormatException catch (error) {
      return error.message;
    }
  }

  /// Where [node] is reached from the node map, as the current settings
  /// would use it. An address that does not parse throws [FormatException].
  ProxyConfigModel _configFor(NodeInfo node, UpstreamTransport? carrier) {
    final endpoint =
        endpointOf(node, carrier ?? carrierFor(node)) ??
        UpstreamEndpoint.parse(node.addr);
    return _config.copyWith(
      serverHost: endpoint.qualifiedHost,
      serverPort: endpoint.port,
    );
  }

  /// Put [node], over the carrier [carrierFor] picks, on the clipboard as a
  /// configuration carrying the current settings.
  Future<void> exportNodeConfig(
    NodeInfo node, {
    UpstreamTransport? carrier,
  }) async {
    final json = jsonEncode(_configFor(node, carrier).toJson());
    final encoded = base64Encode(utf8.encode(json));
    await Clipboard.setData(ClipboardData(text: encoded));
  }

  // A pre-upgrade selection may have only a saved address. Migrate once
  // when that exact socket identifies one catalogue entry. A host match
  // alone, an older native library or a saved user profile is insufficient.
  Future<AccessFailure?> _restoreCatalogueAccess() async {
    final anchor = configuredEndpoint;
    if (anchor == null || _nodes.isEmpty) return null;
    final matches = _nodes.where((node) => isInUse(node, anchor.transport));
    if (matches.length != 1) return null;
    final node = matches.first;
    if (access.snapshot == null) await access.read(afterEdit: true);
    final view = access.snapshot;
    if (view == null ||
        !view.supportsAutoNodes ||
        view.nodeProfile(node.nodeId) != null) {
      return null;
    }
    await confirmQuicSupport(node);
    final edit = view.selectNode(
      node.nodeId,
      endpointsOf(node),
      anchor,
      automatic: true,
    );
    return edit == null ? null : access.apply(edit);
  }

  /// Prepare the exact catalogue endpoints before publishing the new
  /// upstream. Explicit controller and map choices pin only the carrier.
  Future<bool> switchToNode(
    NodeInfo node, {
    UpstreamTransport? carrier,
    bool? automatic,
    bool closeExisting = false,
  }) async {
    if (_isProxyTransitioning) {
      throw StateError(appStrings.proxyOperationIsAlreadyInProgress);
    }
    if (BuildCapabilities.usesPacketTunnel) {
      return _switchToNode(node, carrier, closeExisting);
    }
    if (!websiteRules.isLoaded && _nodes.contains(node)) {
      await websiteRules.refresh();
      if (_isDisposed || _isProxyTransitioning) return false;
    }
    if (!websiteRules.supportsGraphEditor) {
      return _switchToNode(node, carrier, closeExisting);
    }

    _isProxyTransitioning = true;
    _lastError = null;
    _safeNotifyListeners();
    AccessMap? undo;
    final original = _config;
    try {
      if (access.snapshot == null) await access.read(afterEdit: true);
      final view = access.snapshot;
      if (view == null) {
        _lastError = appStrings.accessStatusUnknown;
        return false;
      }
      final profile = view.nodeProfile(node.nodeId);
      final pin = profile?['pinned_endpoint'] as int?;
      final auto = automatic ?? (carrier == null && pin == null);
      if (auto || carrier == null) await confirmQuicSupport(node);
      final saved = AccessSnapshot.endpoints(profile);
      if (auto) {
        carrier = view.upstream?['node_id'] == node.nodeId && saved.isNotEmpty
            ? saved.first.endpoint.transport
            : servesBothCarriers(node)
            ? UpstreamTransport.quic
            : node.carrier;
      } else if (carrier == null && pin != null) {
        carrier = saved.elementAtOrNull(pin)?.endpoint.transport;
      }
      carrier ??= carrierFor(node);
      final anchor = endpointOf(node, carrier);
      if (anchor == null) {
        _lastError = appStrings.accessInvalid;
        return false;
      }
      final known = endpointsOf(node);
      // A failed catalogue read cannot withdraw a previously saved socket.
      if (!quicSupportOf(node).known) {
        for (final old in saved) {
          if (old.endpoint.isQuic && old.endpoint.host == anchor.host) {
            known.add(old.endpoint);
          }
        }
      }
      if (view.upstream?['node_id'] == node.nodeId &&
          saved.isNotEmpty &&
          (auto
              ? !sameSocket(saved.first.endpoint, anchor)
              : !saved.any((p) => sameSocket(p.endpoint, anchor)))) {
        _lastError = appStrings.accessInvalid;
        return false;
      }
      final edit = view.selectNode(node.nodeId, known, anchor, automatic: auto);
      if (edit != null) {
        final error = await access.apply(edit);
        if (error != null ||
            access.snapshot?.nodeProfile(node.nodeId) == null) {
          _lastError = accessError(
            appStrings,
            error ?? AccessFailure.unsupported,
          );
          await access.read(afterEdit: true);
          return false;
        }
        undo = access.snapshot!.update(view.policy);
      }
    } finally {
      _isProxyTransitioning = false;
      _safeNotifyListeners();
    }

    var switched = false;
    try {
      switched =
          (_isRunning && !closeExisting && isInUse(node, carrier)) ||
          await _switchToNode(node, carrier, closeExisting);
      return switched;
    } finally {
      // An intervening edit or an authenticated version upgrade wins over
      // rollback. Never drop a newer policy to undo a failed switch.
      if (!switched && undo != null && original == _config) {
        final error = await access.apply(undo);
        if (error != null) _lastError = accessError(appStrings, error);
      }
      if (undo != null || switched) await access.read(afterEdit: true);
    }
  }

  Future<bool> _switchToNode(
    NodeInfo node,
    UpstreamTransport? carrier,
    bool closeExisting,
  ) async {
    // A failed cold start or route update must retain the previous selection.
    final previousConfig = _config;
    final previousNodeId = _currentNodeId;

    final newConfig = _configFor(
      node,
      carrier,
    ).copyWith(tunEnabled: _isTunRunning);
    final endpoint = UpstreamEndpoint.fromHost(
      newConfig.serverHost,
      newConfig.serverPort,
    );

    // Keep this branching in step with [switchImpactOf], which the node
    // panels use to say what a switch will do before it is made.
    if (_isRunning &&
        _keepsCapture(
          previousConfig,
          newConfig.serverHost,
          newConfig.serverPort,
        )) {
      return _switchLiveNode(node, _supportedConfig(newConfig), closeExisting);
    }

    if (_isRunning && _isTunRunning && !BuildCapabilities.usesPacketTunnel) {
      return _hotSwitchTunNode(node, endpoint, newConfig, closeExisting);
    }

    if (BuildCapabilities.usesPacketTunnel) {
      return _switchPacketTunnelNode(
        node,
        endpoint,
        _supportedConfig(newConfig),
      );
    }

    await _ensureReachable(endpoint);

    updateConfig(newConfig);
    _currentNodeId = node.nodeId;

    // Start proxy with new config
    final started = await start();
    if (!started) {
      _config = previousConfig;
      _currentNodeId = previousNodeId;
      unawaited(_saveConfig());
      _safeNotifyListeners();
    }
    return started;
  }

  /// Start a stopped provider, or replace one that lacks live switching.
  /// Probe after disconnecting so the old VPN cannot capture the new endpoint.
  Future<bool> _switchPacketTunnelNode(
    NodeInfo node,
    UpstreamEndpoint endpoint,
    ProxyConfigModel newConfig,
  ) async {
    if (_isTunBusy) return false;
    final previous = _config;
    final previousNode = _currentNodeId;
    final wasRunning = _service.isRunning;
    _isProxyTransitioning = true;
    _lastError = null;
    _safeNotifyListeners();
    try {
      if (wasRunning) {
        final stopped = await _service.stop();
        if (stopped != ProxyResult.ok && stopped != ProxyResult.notRunning) {
          _lastError = _service.lastError ?? ProxyResult.message(stopped);
          return false;
        }
      }
      String? failure;
      try {
        await _ensureReachable(endpoint);
        final started = await _startService(newConfig);
        if (started != ProxyResult.ok || !_service.isRunning) {
          failure =
              _service.lastError ??
              ProxyResult.message(ProxyResult.runtimeError);
        }
      } catch (error) {
        failure = error.toString();
      }
      if (failure == null) {
        _config = newConfig;
        _currentNodeId = node.nodeId;
        await _saveConfig();
        return true;
      }
      _config = previous;
      _currentNodeId = previousNode;
      _lastError = failure;
      if (wasRunning) {
        // A timed-out start can still be disconnecting in the system. Await
        // cleanup before starting the prior session with its original config.
        final cleaned = await _service.stop();
        final restored =
            cleaned == ProxyResult.ok || cleaned == ProxyResult.notRunning
            ? await _startService(previous)
            : ProxyResult.runtimeError;
        _lastError = restored == ProxyResult.ok && _service.isRunning
            ? appStrings.previousNodeAndTunRoutesWereRestored(failure)
            : appStrings.rollbackCouldNotRestoreTunModeTrafficCaptureIs(
                failure,
                _service.lastError ?? ProxyResult.message(restored),
              );
      }
      await _saveConfig();
      return false;
    } finally {
      _setRunning(_service.isRunning);
      _isTunRunning = _service.isTunRunning;
      _isProxyTransitioning = false;
      _safeNotifyListeners();
    }
  }

  Future<void> _ensureReachable(UpstreamEndpoint endpoint) async {
    // QUIC is authenticated by the native runtime when a session opens.
    // A TCP probe to its UDP port cannot establish reachability.
    if (endpoint.isQuic) return;
    try {
      final socket = await Socket.connect(
        endpoint.host,
        endpoint.port,
        timeout: const Duration(seconds: 5),
      );
      socket.destroy();
    } on SocketException catch (error) {
      throw Exception(appStrings.nodeUnreachable((error.message).toString()));
    } on TimeoutException {
      throw Exception(appStrings.nodeUnreachableConnectionTimeout);
    }
  }

  /// Existing flows retain their endpoint; native route preparation, when
  /// required, completes before the new endpoint becomes visible.
  Future<bool> _switchLiveNode(
    NodeInfo node,
    ProxyConfigModel newConfig,
    bool closeExisting,
  ) async {
    if (_isTunBusy) return false;
    _isTunBusy = true;
    _isProxyTransitioning = true;
    _lastError = null;
    _safeNotifyListeners();
    try {
      final result = await _service.switchUpstream(
        serverHost: newConfig.serverHost,
        serverPort: newConfig.serverPort,
      );
      if (result != ProxyResult.ok) {
        _lastError = _service.lastError ?? ProxyResult.message(result);
        return false;
      }
      return await _commitSwitchedNode(node, newConfig, closeExisting);
    } catch (error) {
      _lastError = appStrings.failedToSwitchUpstream(error.toString());
      return false;
    } finally {
      _setRunning(_service.isRunning);
      _isTunRunning = _service.isTunRunning;
      _isTunBusy = false;
      _isProxyTransitioning = false;
      _safeNotifyListeners();
    }
  }

  Future<bool> _commitSwitchedNode(
    NodeInfo node,
    ProxyConfigModel config,
    bool closeExisting,
  ) async {
    _config = config;
    _currentNodeId = node.nodeId;
    _lastError = null;
    try {
      if (closeExisting) {
        final result = await _service.closeListenerSessions();
        if (result != ProxyResult.ok) {
          _lastError = _service.lastError ?? ProxyResult.message(result);
          return false;
        }
      }
      return true;
    } finally {
      await _saveConfig();
    }
  }

  /// Switch a running TUN session without releasing the local proxy port.
  ///
  /// TUN routes contain an explicit exception for the remote proxy address.
  /// The native API consequently requires this order: stop only capture,
  /// validate and atomically replace the upstream, then recreate capture with
  /// the new route exception. Any failure restores the previous endpoint and
  /// TUN policy before returning to the UI.
  Future<bool> _hotSwitchTunNode(
    NodeInfo node,
    UpstreamEndpoint endpoint,
    ProxyConfigModel newConfig,
    bool closeExisting,
  ) async {
    if (_isTunBusy) {
      _lastError = appStrings.waitForTheCurrentTunOperationToFinish;
      _safeNotifyListeners();
      return false;
    }

    final previousConfig = _config.copyWith(tunEnabled: true);
    _isTunBusy = true;
    _lastError = null;
    _safeNotifyListeners();

    try {
      final stopResult = await _stopConfiguredTun();
      if (stopResult != ProxyResult.ok &&
          stopResult != ProxyResult.notRunning) {
        _lastError =
            _service.lastError ??
            appStrings.failedToPauseTunForNodeSwitch(
              (ProxyResult.message(stopResult)).toString(),
            );
        _isTunRunning = _service.isTunRunning;
        if (!_isTunRunning) {
          _config = _config.copyWith(tunEnabled: false);
          await _saveConfig();
        }
        return false;
      }

      // Validate after route cleanup. This also works on platforms where
      // process-based self bypass is unavailable and a new endpoint would
      // otherwise be captured by the still-active TUN route.
      try {
        await _ensureReachable(endpoint);
      } catch (error) {
        return await _restorePreviousTun(
          previousConfig,
          appStrings.cannotSwitchTo(
            (node.displayName).toString(),
            (error).toString(),
          ),
          endpointChanged: false,
        );
      }

      final switchResult = await _service.switchUpstream(
        serverHost: newConfig.serverHost,
        serverPort: newConfig.serverPort,
      );
      if (switchResult != ProxyResult.ok) {
        return await _restorePreviousTun(
          previousConfig,
          _service.lastError ??
              appStrings.failedToSwitchUpstream(
                (ProxyResult.message(switchResult)).toString(),
              ),
          endpointChanged: false,
        );
      }

      _config = newConfig;
      final startResult = await _startConfiguredTun();
      if (startResult != ProxyResult.ok) {
        final switchError =
            _service.lastError ??
            appStrings.failedToRestartTunFor(
              (node.displayName).toString(),
              (ProxyResult.message(startResult)).toString(),
            );
        return await _restorePreviousTun(
          previousConfig,
          switchError,
          endpointChanged: true,
        );
      }

      _isTunRunning = true;
      return await _commitSwitchedNode(
        node,
        newConfig.copyWith(tunEnabled: true),
        closeExisting,
      );
    } finally {
      _isTunBusy = false;
      _safeNotifyListeners();
    }
  }

  Future<bool> _restorePreviousTun(
    ProxyConfigModel previousConfig,
    String failure, {
    required bool endpointChanged,
  }) async {
    String? rollbackError;
    if (endpointChanged) {
      final switchBackResult = await _service.switchUpstream(
        serverHost: previousConfig.serverHost,
        serverPort: previousConfig.serverPort,
      );
      if (switchBackResult != ProxyResult.ok) {
        rollbackError =
            _service.lastError ??
            appStrings.upstreamRollbackReturned(
              (ProxyResult.message(switchBackResult)).toString(),
            );
      }
    }

    if (rollbackError == null) {
      _config = previousConfig;
      final restoreResult = await _startConfiguredTun();
      if (restoreResult != ProxyResult.ok) {
        rollbackError =
            _service.lastError ?? ProxyResult.message(restoreResult);
      }
    }

    if (rollbackError == null) {
      _config = previousConfig.copyWith(tunEnabled: true);
      _isTunRunning = true;
      _lastError = appStrings.previousNodeAndTunRoutesWereRestored(
        (failure).toString(),
      );
    } else {
      _config = previousConfig.copyWith(tunEnabled: false);
      _isTunRunning = false;
      _lastError = appStrings.rollbackCouldNotRestoreTunModeTrafficCaptureIs(
        (failure).toString(),
        (rollbackError).toString(),
      );
    }
    await _saveConfig();
    return false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _isDisposed = true;
    _nodeCatalogSaveTimer?.cancel();
    _logNotificationTimer?.cancel();
    _connectionTimer?.cancel();
    unawaited(_saveNodeCatalogPreferences());
    _logSubscription?.cancel();
    _connectionSubscription?.cancel();
    unawaited(_desktopLogService.dispose());
    localController.dispose();
    access.dispose();
    websiteRules.dispose();
    _service.dispose();
    unawaited(_subscriptionService?.stop() ?? Future<void>.value());
    logRevision.dispose();
    super.dispose();
  }
}
