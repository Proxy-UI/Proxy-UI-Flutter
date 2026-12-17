import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/adaptive_access.dart';
import '../../models/country_atlas.dart';
import '../../models/node_model.dart';
import '../../models/upstream_endpoint.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../services/build_capabilities.dart';
import '../../utils/toast_utils.dart';
import '../routing/pin_info.dart';
import 'galaxy/galaxy_model.dart';

/// The galaxy's view of every node in the catalogue, each over the carrier
/// the node map uses for it.
List<GalaxyNode> galaxyNodesOf(ProxyState state, {NodeActions? actions}) => [
  for (final node in state.nodes)
    _galaxyNodeOf(
      state,
      node,
      actions?.carrierFor(node) ?? state.carrierFor(node),
    ),
];

GalaxyNode _galaxyNodeOf(
  ProxyState state,
  NodeInfo node,
  UpstreamTransport carrier,
) {
  return GalaxyNode(
    node: node,
    country: normalizeCountryCode(state.effectiveCountry(node, carrier)),
    health: state.healthOf(node, carrier),
    current: state.isCurrentNode(node),
    latencyMs: state.latencyOf(node, carrier),
    quic: state.quicSupportOf(node).isAvailable,
    carrier: carrier,
    alternate: carrier == node.carrier ? null : state.endpointOf(node, carrier),
  );
}

/// Ask the catalogue which nodes serve QUIC once a page shows them, rather
/// than on every launch. [ProxyState.lookUpQuicSupport] asks once per load.
void askQuicSupportAfterFrame(ProxyState state) {
  if (state.hasAskedQuicSupport || state.nodes.isEmpty) return;
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => state.lookUpQuicSupport(),
  );
}

/// What a user can do to a node, with the feedback each action gives, shared
/// by the galaxy, the list and the dashboard so they never disagree.
///
/// Tests and connections follow the selected graph pin while inspecting
/// one, otherwise the map's TCP/QUIC preference.
class NodeActions extends ChangeNotifier {
  NodeActions(this.state, {this.onPinCleared, this.onGraph});

  final ProxyState state;
  final VoidCallback? onPinCleared;
  final ValueChanged<String>? onGraph;

  /// Inspecting a graph pin must not rewrite the catalogue preference.
  NodeTarget? focusedPin;
  bool? _automatic;
  String? _choiceNode;

  bool? _choiceFor(NodeInfo node) =>
      _choiceNode == null || _choiceNode == node.nodeId ? _automatic : null;

  bool get _adaptive =>
      state.websiteRules.supportsGraphEditor &&
      !BuildCapabilities.usesPacketTunnel;

  AccessMap? _profile(NodeInfo node) =>
      _adaptive ? state.access.snapshot?.nodeProfile(node.nodeId) : null;

  bool canChooseAutomatic(NodeInfo node) {
    if (!_adaptive) return false;
    final view = state.access.snapshot;
    if (view?.upstream?['node_id'] != node.nodeId) {
      return view?.supportsAutoNodes ?? true;
    }
    final profile = view!.upstream!;
    return profile['mode'] == 'auto' &&
        (AccessSnapshot.endpoints(profile).length > 1 ||
            profile['allow_advertised_ports'] == true);
  }

  bool automaticFor(NodeInfo node) =>
      focusedPin == null &&
      canChooseAutomatic(node) &&
      (_choiceFor(node) ?? _profile(node)?['pinned_endpoint'] == null);

  void chooseAutomatic(NodeInfo node) {
    _choiceNode = node.nodeId;
    _automatic = true;
    _clearFocus();
  }

  UpstreamTransport carrierFor(NodeInfo node) {
    final profile = _profile(node);
    final saved = AccessSnapshot.endpoints(profile);
    final pinned = profile?['pinned_endpoint'] as int?;
    if (automaticFor(node)) {
      // Existing user profiles keep their exact management anchor.
      if (state.access.snapshot?.upstream?['node_id'] == node.nodeId &&
          saved.isNotEmpty) {
        return saved.first.endpoint.transport;
      }
      return state.servesBothCarriers(node)
          ? UpstreamTransport.quic
          : node.carrier;
    }
    if (focusedPin == null && _choiceFor(node) == null && pinned != null) {
      final ep = saved.elementAtOrNull(pinned)?.endpoint;
      if (ep != null) {
        final known = state.endpointOf(node, ep.transport);
        if (known != null && sameSocket(ep, known)) return ep.transport;
      }
    }
    final pin = focusedPin;
    return pin != null && matchesPin(state, node, pin)
        ? pin.endpoint.transport
        : state.carrierFor(node);
  }

  void chooseCarrier(UpstreamTransport selection, {NodeInfo? node}) {
    _choiceNode = node?.nodeId;
    _automatic = false;
    state.setPreferredCarrier(selection);
    _clearFocus();
  }

  void _clearFocus() {
    if (focusedPin != null) {
      focusedPin = null;
      onPinCleared?.call();
    }
    notifyListeners();
  }

  final Set<String> _switching = {};
  final Map<String, String> _switchErrors = {};
  bool _testingMany = false;

  /// Whether any of [nodes] serves both carriers, so that choosing one
  /// means anything.
  bool offersCarrierChoice(Iterable<NodeInfo> nodes) =>
      nodes.any(state.servesBothCarriers);

  bool isSwitching(NodeInfo node) => _switching.contains(node.storageKey);

  /// Why the last [connect] to [node] failed, in the runtime's own words,
  /// until it is tried again or another switch succeeds.
  String? switchError(NodeInfo node) => _switchErrors[node.storageKey];

  /// Whether [connect] restarts TUN capture to reach [node]'s host.
  bool restartsTun(NodeInfo node) =>
      state.switchImpactOf(node, carrierFor(node)) == SwitchImpact.restartsTun;

  bool get isSwitchingAny => _switching.isNotEmpty;

  bool get testingMany => _testingMany;

  /// The share of a [testMany] run that has answered.
  ///
  /// Determinate on purpose: an indeterminate spinner animates every frame,
  /// and any animation makes the engine raster the whole window again — the
  /// galaxy included — for as long as the slowest node takes to time out.
  double get testProgress => _testProgress;
  double _testProgress = 0;

  /// Whether traffic already goes through [node] over the carrier [connect]
  /// would use.
  bool inUse(NodeInfo node) {
    final carrier = carrierFor(node);
    if (!state.isRunning || !state.isInUse(node, carrier)) return false;
    if (!_adaptive) return true;
    final profile = _profile(node);
    if (profile == null) {
      return state.access.snapshot?.supportsAutoNodes == false;
    }
    if (profile['mode'] != 'auto') return true;
    if (automaticFor(node)) return profile['pinned_endpoint'] == null;
    final endpoint = state.endpointOf(node, carrier);
    final index = AccessSnapshot.endpoints(
      profile,
    ).indexWhere((p) => endpoint != null && sameSocket(endpoint, p.endpoint));
    return index == -1 || profile['pinned_endpoint'] == index;
  }

  /// Whether [connect] can run for [node] right now. Connecting to the
  /// current node over its other carrier is a switch like any other.
  bool canConnect(NodeInfo node, {bool single = false}) =>
      (single || !inUse(node)) &&
      (!single || !state.websiteRules.isBusy) &&
      !state.isTunBusy &&
      !state.isProxyOperationInProgress &&
      _switching.isEmpty;

  Future<void> connect(
    BuildContext context,
    NodeInfo node, {
    bool single = false,
  }) async {
    final strings = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    if (!canConnect(node, single: single)) return;
    _switching.add(node.storageKey);
    _switchErrors.remove(node.storageKey);
    notifyListeners();
    void fail(String message) {
      _switchErrors[node.storageKey] = message;
      ToastUtils.showError(message);
    }

    try {
      final access = state.access;
      if (state.websiteRules.supportsGraphEditor &&
          !BuildCapabilities.usesPacketTunnel &&
          access.snapshot == null) {
        await access.read(afterEdit: true);
        if (access.snapshot == null) {
          fail(strings.accessStatusUnknown);
          return;
        }
      }
      final automatic = automaticFor(node);
      // Keep the old graph in charge if the upstream switch fails. A user
      // can also choose the already configured node to leave graph mode.
      final carrier = carrierFor(node);
      final success =
          (!_adaptive && state.isRunning && state.isInUse(node, carrier)) ||
          await state.switchToNode(
            node,
            carrier: carrier,
            automatic: automatic,
          );
      if (success) {
        if (single && await state.websiteRules.setGraphsPaused(true) != null) {
          fail(strings.routePauseFailed);
          return;
        }
        // Another node's failure is history once a switch went through.
        _switchErrors.clear();
        ToastUtils.showSuccess(
          strings.switchedTo(
            automatic ? node.nodeId : _label(node, carrier, strings, language),
          ),
        );
      } else {
        fail(state.lastError ?? strings.failedToSwitchNode);
      }
    } catch (error) {
      fail(strings.failedToSwitch(error.toString()));
    } finally {
      _switching.remove(node.storageKey);
      if (hasListeners) notifyListeners();
    }
  }

  Future<void> test(BuildContext context, NodeInfo node) async {
    final strings = context.l10n;
    final verification = await state.verifyNode(
      node,
      carrier: carrierFor(node),
    );
    if (verification == null) return;
    if (verification.isVerified) {
      ToastUtils.showSuccess(
        strings.trafficLeavesFrom(
          verification.countryCode,
          verification.egressIp.isEmpty ? '' : ' (${verification.egressIp})',
        ),
      );
    } else {
      ToastUtils.showError(
        verification.error ?? strings.couldNotReach(node.addr),
      );
    }
  }

  /// Test [nodes] together and report how many answered, and how many of
  /// them over QUIC.
  Future<void> testMany(BuildContext context, List<NodeInfo> nodes) async {
    if (_testingMany || nodes.isEmpty) return;
    final strings = context.l10n;
    _testingMany = true;
    _testProgress = 0;
    notifyListeners();
    final List<NodeVerification?> results;
    try {
      results = await state.verifyNodes(
        nodes,
        onProgress: (answered, total) {
          _testProgress = answered / total;
          notifyListeners();
        },
      );
    } finally {
      _testingMany = false;
      notifyListeners();
    }
    final failures = results
        .where((verification) => verification?.isVerified != true)
        .length;
    final overQuic = results
        .where(
          (verification) => verification?.carrier == UpstreamTransport.quic,
        )
        .length;
    final count = nodes.length.toString();
    final summary = [
      if (failures == 0)
        strings.testedNodes(count)
      else
        strings.testedReachableFailed(
          count,
          (nodes.length - failures).toString(),
          failures.toString(),
        ),
      if (overQuic > 0) strings.overQuicCount(overQuic.toString()),
    ].join(' · ');
    failures == 0
        ? ToastUtils.showSuccess(summary)
        : ToastUtils.showError(summary);
  }

  Future<void> copyAddress(BuildContext context, NodeInfo node) async {
    final strings = context.l10n;
    try {
      final carrier = carrierFor(node);
      final alternate = carrier == node.carrier
          ? null
          : state.endpointOf(node, carrier);
      await Clipboard.setData(
        ClipboardData(
          text: alternate == null ? node.addr : 'quic://${alternate.address}',
        ),
      );
      ToastUtils.showSuccess(strings.addressCopied);
    } catch (error) {
      ToastUtils.showError(strings.failedToCopy(error.toString()));
    }
  }

  Future<void> export(BuildContext context, NodeInfo node) async {
    final strings = context.l10n;
    try {
      await state.exportNodeConfig(node, carrier: carrierFor(node));
      ToastUtils.showSuccess(strings.configExportedToClipboard);
    } catch (error) {
      ToastUtils.showError(strings.failedToExport(error.toString()));
    }
  }

  String _label(
    NodeInfo node,
    UpstreamTransport carrier,
    AppLocalizations strings,
    String language,
  ) {
    final code = normalizeCountryCode(state.effectiveCountry(node, carrier));
    final place = code.isEmpty
        ? strings.galaxyUnlocated
        : countryName(code, language);
    final endpoint = state.endpointOf(node, carrier);
    return '$place · ${endpoint?.label ?? node.addr}';
  }
}
