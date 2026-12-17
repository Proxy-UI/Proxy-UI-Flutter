import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../models/node_health.dart';
import '../models/proxy_config.dart';
import '../models/route_traffic.dart';
import '../models/upstream_endpoint.dart';
import '../models/website_rule.dart';
import '../providers/proxy_provider.dart';
import '../services/build_capabilities.dart';
import '../theme/app_theme.dart';
import '../widgets/lan_proxy_link.dart';
import '../widgets/node_badges.dart';
import 'nodes/control_server_dialog.dart';
import 'nodes/galaxy/routed_galaxy.dart';
import 'nodes/galaxy/galaxy_model.dart';
import 'routing/automatic_routes.dart';
import 'routing/graph_actions.dart';
import 'routing/pin_info.dart';
import 'routing/route_details.dart';
import 'routing/traffic_builder.dart';
import 'nodes/node_actions.dart';
import 'nodes/node_details_panel.dart';
import 'nodes/nodes_page.dart';
import '../utils/toast_utils.dart';
import 'proxy_controls.dart';

/// The connection at a glance.
///
/// On a desktop window the node galaxy fills the page and the controls float
/// over its left edge in one compact panel: the power control, the node in
/// use, traffic capture and the local proxy. On a phone, or any window too
/// small for the galaxy to read, the panel fills one screen and the galaxy is
/// a button away. Clicking a country or a node opens it on the node map.
class DashboardPage extends StatelessWidget {
  const DashboardPage({
    super.key,
    required this.onOpenNodes,
    this.onExpandGalaxy,
  });

  /// Open the node map, selecting [selection] when given.
  final ValueChanged<GalaxyLocation?> onOpenNodes;
  final VoidCallback? onExpandGalaxy;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ProxyState>();
    askQuicSupportAfterFrame(state);
    final nodes = galaxyNodesOf(state);
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= 900 && box.maxHeight >= 520) {
          return _GalaxyDashboard(
            state: state,
            nodes: nodes,
            onOpenNodes: onOpenNodes,
            onExpandGalaxy: onExpandGalaxy,
          );
        }
        final panel = _ControlPanel(
          state: state,
          nodes: nodes,
          onOpenNodes: onOpenNodes,
          floating: false,
        );
        final map = _NodeMapButton(
          nodes: nodes,
          onOpen: () => onOpenNodes(null),
        );
        final width = box.maxWidth < 560 ? box.maxWidth : 560.0;
        // Everything fits one screen; only a very short window scrolls.
        if (box.maxHeight >= 520) {
          return Center(
            child: SizedBox(
              width: width,
              height: box.maxHeight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: panel),
                    const SizedBox(height: 12),
                    map,
                  ],
                ),
              ),
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Center(
            child: SizedBox(
              width: width - 32,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: 480, child: panel),
                  const SizedBox(height: 12),
                  map,
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The galaxy filling the page, with the control panel over its left edge.
class _GalaxyDashboard extends StatefulWidget {
  const _GalaxyDashboard({
    required this.state,
    required this.nodes,
    required this.onOpenNodes,
    required this.onExpandGalaxy,
  });

  final ProxyState state;
  final List<GalaxyNode> nodes;
  final ValueChanged<GalaxyLocation?> onOpenNodes;
  final VoidCallback? onExpandGalaxy;

  @override
  State<_GalaxyDashboard> createState() => _GalaxyDashboardState();
}

class _GalaxyDashboardState extends State<_GalaxyDashboard> {
  static const double _panelWidth = 360;
  List<GalaxyNode>? _nodes;
  GalaxyScene _scene = GalaxyScene.empty;
  String? _graphId;

  void _syncScene() {
    final previous = _nodes;
    final next = widget.nodes;
    if (previous != null &&
        previous.length == next.length &&
        _scene.connected == widget.state.isRunning &&
        Iterable<int>.generate(next.length).every((i) {
          final a = previous[i], b = next[i];
          return a.id == b.id &&
              a.country == b.country &&
              a.health == b.health &&
              a.current == b.current &&
              a.latencyMs == b.latencyMs &&
              a.quic == b.quic &&
              a.carrier == b.carrier &&
              a.alternate?.port == b.alternate?.port &&
              identical(a.node, b.node);
        })) {
      return;
    }
    _nodes = next;
    _scene = buildGalaxyScene(next, connected: widget.state.isRunning);
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final onOpenNodes = widget.onOpenNodes;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Card(
        key: const Key('galaxy-dashboard'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: Stack(
          children: [
            Positioned.fill(
              child: ListenableBuilder(
                listenable: state.websiteRules,
                builder: (context, _) {
                  final openMap = IconButton(
                    key: const Key('open-node-map'),
                    tooltip: context.l10n.openNodeMap,
                    onPressed: widget.onExpandGalaxy ?? () => onOpenNodes(null),
                    icon: const Icon(Icons.fullscreen_rounded),
                  );
                  _syncScene();
                  final scene = _scene;
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: RoutedGalaxy(
                          state: state,
                          scene: scene,
                          text: galaxyTextFor(context),
                          selected: null,
                          graphId: _graphId,
                          onGraph: (id) => setState(() => _graphId = id),
                          onLocate: onOpenNodes,
                          onSelect: (id) {
                            if (id != null) onOpenNodes(GalaxyLocation(id));
                          },
                          // Framed in the part the panel leaves uncovered.
                          inset: const EdgeInsets.only(
                            left: _panelWidth + 24,
                            top: 40,
                          ),
                        ),
                      ),
                      Positioned(
                        top: 14,
                        left: _panelWidth + 40,
                        right: 14,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                scene.isEmpty
                                    ? ''
                                    : _summary(context, widget.nodes),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            openMap,
                          ],
                        ),
                      ),
                      if (state.nodes.isEmpty)
                        Positioned.fill(
                          left: _panelWidth + 24,
                          // Below the home star, which sits at the centre.
                          child: Align(
                            alignment: const Alignment(0, 0.4),
                            child: FilledButton.icon(
                              onPressed: () =>
                                  ControlServerDialog.show(context),
                              icon: const Icon(Icons.hub_outlined),
                              label: Text(context.l10n.setUpControlServer),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            Positioned(
              left: 14,
              top: 14,
              bottom: 14,
              width: _panelWidth,
              child: Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  child: _ControlPanel(
                    state: state,
                    nodes: widget.nodes,
                    onOpenNodes: onOpenNodes,
                    floating: true,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _summary(BuildContext context, List<GalaxyNode> nodes) {
  final regions = nodes
      .map((node) => node.country)
      .where((code) => code.isNotEmpty)
      .toSet()
      .length;
  final available = nodes.where((node) => node.health.isAvailable).length;
  return context.l10n.nodeMapSummary(regions, available, nodes.length);
}

/// Everything the user controls: one panel floating over the galaxy with
/// the power control beside its status, or, on a phone, the power control
/// centred on the page above a card of rows. The power area there is open
/// page rather than a tall empty box.
class _ControlPanel extends StatelessWidget {
  const _ControlPanel({
    required this.state,
    required this.nodes,
    required this.onOpenNodes,
    required this.floating,
  });

  final ProxyState state;
  final List<GalaxyNode> nodes;
  final ValueChanged<GalaxyLocation?> onOpenNodes;
  final bool floating;

  // The status names the default graph or the ordinary upstream. The
  // separate traffic row can point at a busier, site-specific graph.
  void _openConnection(BuildContext context) {
    final traffic = state.websiteRules.traffic.value;
    final graph = traffic.primary;
    if (!traffic.paused && graph != null) {
      final next = state.access.nextPin(
        graph.graph,
        listenerRunning: traffic.running,
      );
      final pin = state.access.snapshot?.decision(graph.graph) != null
          ? next
          : traffic.leadingExit(within: graph)?.pin ?? next;
      final node = pin == null ? null : pinNode(state, pin);
      if (node == null) {
        showRouteDetails(context, state, graphId: graph.graph.id);
        return;
      }
      onOpenNodes(
        GalaxyLocation(node.storageKey, pin: pin, graphId: graph.graph.id),
      );
      return;
    }
    final endpoint = state.configuredEndpoint;
    final ordinary = state.access.snapshot?.ordinary(endpoint);
    final choice = (ordinary?.busiest ?? ordinary?.choice)?.pin;
    if (traffic.running && choice != null) {
      final match = pinNode(state, choice);
      if (match != null) {
        onOpenNodes(GalaxyLocation(match.storageKey, pin: choice));
        return;
      }
    }
    final node = nodes.where((node) => node.current).firstOrNull;
    onOpenNodes(
      GalaxyLocation(
        node?.id ?? homeId,
        pin: node == null || endpoint == null
            ? null
            : NodeTarget(node.node.nodeId, endpoint),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = [
      TrafficBuilder(
        store: state.websiteRules,
        builder: (context, traffic) => ListenableBuilder(
          listenable: state.access.choices,
          builder: (_, _) =>
              !traffic.paused && (traffic.primary != null || traffic.hasTraffic)
              ? _RouteRow(
                  state: state,
                  traffic: traffic,
                  onOpenNodes: onOpenNodes,
                )
              : _CurrentNodeRow(
                  state: state,
                  nodes: nodes,
                  onOpen: () => _openConnection(context),
                ),
        ),
      ),
      const Divider(height: 1, indent: 20, endIndent: 20),
      _CaptureRow(state: state),
      const Divider(height: 1, indent: 20, endIndent: 20),
      _LocalProxyRow(state: state),
    ];
    if (floating) {
      return Material(
        key: const Key('control-panel'),
        color: scheme.surfaceContainerLow,
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.35),
        surfaceTintColor: Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PowerSection(
              state: state,
              onOpen: () => _openConnection(context),
              horizontal: true,
            ),
            ...rows,
            const SizedBox(height: 6),
          ],
        ),
      );
    }
    return Column(
      key: const Key('control-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _PowerSection(
                state: state,
                onOpen: () => _openConnection(context),
                horizontal: false,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
      ],
    );
  }
}

/// The power control and what the connection is.
class _PowerSection extends StatelessWidget {
  const _PowerSection({
    required this.state,
    required this.horizontal,
    required this.onOpen,
  });

  final VoidCallback onOpen;

  final ProxyState state;

  /// Side by side, for the floating panel; stacked and centred otherwise.
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final running = state.isRunning;
    final busy = state.isProxyOperationInProgress || state.isTunBusy;
    final endpoint = state.config.serverHost.isEmpty
        ? context.l10n.configureAServerToGetStarted
        : endpointLabel(state.config.serverHost, state.config.serverPort);
    final align = horizontal
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.center;
    final status = Tooltip(
      message: context.l10n.routeLocate,
      child: InkWell(
        key: const Key('connection-location'),
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: align,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              busy
                  ? context.l10n.working
                  : running
                  ? context.l10n.connected
                  : context.l10n.disconnected,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: running ? scheme.primary : scheme.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            ListenableBuilder(
              listenable: Listenable.merge([
                state.websiteRules,
                if (!horizontal) state.access.choices,
              ]),
              builder: (context, _) {
                final store = state.websiteRules;
                final graph = store.graph(store.defaultId);
                final label = Text(
                  graph == null || store.graphsPaused
                      ? endpoint
                      : context.l10n.routeDefaultName(graph.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                );
                if (horizontal ||
                    !running ||
                    graph == null ||
                    store.graphsPaused) {
                  return label;
                }
                final view = state.access.snapshot;
                final decision = view?.decision(graph);
                if (decision == null || view?.running != true) return label;
                final pin = decision.choice?.pin;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    label,
                    Text(
                      pin == null
                          ? context.l10n.accessUnavailable
                          : '${context.l10n.routeNext} · ${accessEndpoint(pin)}',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.primary,
                      ),
                    ),
                  ],
                );
              },
            ),
            Text(
              connectionModeLabel(context, state),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
    if (horizontal) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Row(
          children: [
            _PowerButton(state: state, size: 96),
            const SizedBox(width: 14),
            Expanded(child: status),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PowerButton(state: state, size: 128),
          const SizedBox(height: 12),
          status,
        ],
      ),
    );
  }
}

/// Only a completed connection operation gets a pulse. Showing an existing
/// connection or receiving a status update must not replay it.
class _PowerButton extends StatefulWidget {
  const _PowerButton({required this.state, required this.size});

  final ProxyState state;
  final double size;

  @override
  State<_PowerButton> createState() => _PowerButtonState();
}

class _PowerButtonState extends State<_PowerButton>
    with SingleTickerProviderStateMixin {
  bool _connecting = false;
  late final AnimationController _halo = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_PowerButton old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final state = widget.state;
    final wasConnecting = _connecting;
    _connecting = state.isProxyOperationInProgress && !state.isRunning;
    final animate =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (!animate || !state.isRunning) {
      if (_halo.isAnimating) _halo.value = 1;
    } else if (wasConnecting) {
      _halo.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _halo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = widget.state;
    final running = state.isRunning;
    final busy = state.isProxyOperationInProgress || state.isTunBusy;
    final still = MediaQuery.disableAnimationsOf(context);
    final size = widget.size;
    // Before any server is configured, the one obvious control on the page
    // leads to the configuration instead of sitting there disabled.
    final unconfigured = state.config.serverHost.isEmpty && !running;
    final label = unconfigured
        ? context.l10n.configureAServerToGetStarted
        : running
        ? context.l10n.tapToDisconnect
        : context.l10n.tapToConnect;
    return Semantics(
      button: true,
      toggled: running,
      label: label,
      child: Tooltip(
        message: label,
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (running && !still)
                AnimatedBuilder(
                  animation: _halo,
                  builder: (context, _) {
                    final t = _halo.value;
                    return Container(
                      width: size * (0.78 + t * 0.22),
                      height: size * (0.78 + t * 0.22),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: scheme.primary.withValues(
                            alpha: (1 - t) * 0.5,
                          ),
                          width: 2,
                        ),
                      ),
                    );
                  },
                ),
              SizedBox.square(
                dimension: size * 0.74,
                child: FilledButton(
                  key: const Key('power-button'),
                  style: FilledButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                    elevation: running ? 3 : 0,
                    backgroundColor: running
                        ? scheme.primary
                        : unconfigured
                        ? scheme.secondaryContainer
                        : scheme.surfaceContainerHighest,
                    foregroundColor: running
                        ? scheme.onPrimary
                        : unconfigured
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                  onPressed: unconfigured
                      ? () => showConfigDialog(context)
                      : canToggleProxy(state)
                      ? () => toggleProxy(context)
                      : null,
                  child: busy
                      ? SizedBox.square(
                          dimension: size * 0.24,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: running ? scheme.onPrimary : scheme.primary,
                          ),
                        )
                      : Icon(
                          unconfigured ? Icons.tune : Icons.power_settings_new,
                          size: size * 0.32,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One row of the panel: an icon, a title over a line of detail, and the
/// row's own controls.
class _PanelRow extends StatelessWidget {
  const _PanelRow({
    super.key,
    required this.leading,
    required this.title,
    required this.detail,
    this.trailing = const [],
    this.onTap,
    this.detailColor,
  });

  final Widget leading;
  final String title;
  final String detail;
  final List<Widget> trailing;
  final VoidCallback? onTap;
  final Color? detailColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
      child: Row(
        children: [
          SizedBox.square(dimension: 32, child: Center(child: leading)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: detailColor ?? scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          ...trailing,
        ],
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

/// The node traffic goes through, with how it last answered over the
/// carrier in use; opens it on the node map.
class _RouteRow extends StatelessWidget {
  const _RouteRow({
    required this.state,
    required this.traffic,
    required this.onOpenNodes,
  });
  final ValueChanged<GalaxyLocation?> onOpenNodes;
  final ProxyState state;
  final RouteTraffic traffic;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final first = traffic.leadingExit();
    final primary = traffic.primary;
    final pin =
        first?.pin ??
        (primary == null
            ? null
            : state.access.nextPin(
                primary.graph,
                listenerRunning: traffic.running,
              ));
    final focus = first?.graph ?? primary;
    final automatic =
        focus != null && state.access.snapshot?.decision(focus.graph) != null;
    final wires = first != null && first.counts.open > 0
        ? first.graph.activeWires(first.pin)
        : '';
    final node = pin == null ? null : pinNode(state, pin);
    final code = pin == null ? '' : pinCountry(state, node, pin);
    final place = pinPlace(context, code);
    final destinations = traffic.exits
        .map((entry) => entry.pin.key)
        .toSet()
        .length;
    return _PanelRow(
      key: const Key('current-route'),
      onTap: node != null
          ? () => onOpenNodes(
              GalaxyLocation(
                node.storageKey,
                graphId: (first?.graph ?? primary)?.graph.id,
                pin: pin,
              ),
            )
          : () => showRouteDetails(
              context,
              state,
              graphId: (first?.graph ?? primary)?.graph.id,
            ),
      leading: first == null
          ? Icon(Icons.account_tree_outlined, color: theme.colorScheme.primary)
          : CountryFlagBadge(code: code, size: 30),
      title: automatic && pin != null
          ? '${focus.graph.name} · ${first == null ? s.routeNext : place} · ${accessEndpoint(pin)}'
          : first == null
          ? primary?.graph.name ?? s.routeLiveMap
          : destinations == 1
          ? '$place · ${first.graph.graph.name}'
          : s.routeMoreNodes(place, destinations),
      detail: [
        if (wires.isNotEmpty) '${s.routeInUseNow} · $wires',
        trafficLabel(s, traffic, traffic.total),
      ].join(' · '),
      trailing: [
        Icon(
          Icons.my_location_outlined,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ],
    );
  }
}

class _CurrentNodeRow extends StatelessWidget {
  const _CurrentNodeRow({
    required this.state,
    required this.nodes,
    required this.onOpen,
  });

  final ProxyState state;
  final List<GalaxyNode> nodes;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final current = nodes.where((node) => node.current).firstOrNull;
    final automatic = state.isRunning
        ? state.access.snapshot?.ordinary(state.configuredEndpoint)
        : null;
    final pin = automatic?.choice?.pin;
    final live = automatic?.busiest;
    final endpoint = live?.pin.endpoint ?? state.configuredEndpoint;
    final wires = state.isRunning
        ? state.access.snapshot?.openWires(endpoint, live) ?? ''
        : '';
    final carrier =
        live?.pin.endpoint.transport ??
        pin?.endpoint.transport ??
        state.currentCarrier ??
        UpstreamTransport.tcp;
    return _PanelRow(
      key: const Key('current-node'),
      onTap: onOpen,
      leading: CountryFlagBadge(code: current?.country ?? '', size: 30),
      title: endpoint != null && wires.isNotEmpty
          ? '${endpoint.transport.label} ${endpoint.port} · $wires'
          : current == null
          ? context.l10n.currentNodeTitle
          : placeName(context, current.country),
      detail: automatic != null
          ? pin == null
                ? context.l10n.accessUnavailable
                : '${context.l10n.routeNext} · ${accessEndpoint(pin)}'
          : state.websiteRules.graphsPaused
          ? context.l10n.routeSingleMode
          : current == null
          ? context.l10n.noCurrentNode
          : UpstreamEndpoint.tryFromHost(
                  state.config.serverHost,
                  state.config.serverPort,
                )?.address ??
                current.address,
      trailing: [
        if (state.websiteRules.graphsPaused)
          ResumeGraphs(state.websiteRules, compact: true)
        else if (wires.isEmpty &&
            current != null &&
            (automatic == null || pin != null))
          HealthChip(
            health: state.healthOf(current.node, carrier),
            latencyMs: state.latencyOf(current.node, carrier),
            overQuic: carrier == UpstreamTransport.quic,
          ),
        Icon(
          Icons.my_location_outlined,
          size: 18,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ],
    );
  }
}

/// Traffic capture: TUN on desktop, the platform VPN on Android and in the
/// App Store build.
class _CaptureRow extends StatelessWidget {
  const _CaptureRow({required this.state});

  final ProxyState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = _PanelRow(
      key: const Key('capture-row'),
      leading: Icon(
        state.isTunRunning ? Icons.shield : Icons.shield_outlined,
        color: state.isTunRunning ? scheme.primary : scheme.onSurfaceVariant,
      ),
      title: captureIsVpn ? context.l10n.vpnService : context.l10n.tunMode,
      detail: captureStatusLabel(context, state),
      detailColor: state.isTunRunning ? scheme.primary : null,
      trailing: [
        if (supportsTunProcessBypass)
          IconButton(
            onPressed: () => showTunProcessDialog(context),
            icon: const Icon(Icons.security_outlined),
            tooltip: context.l10n.tunBypassProcesses(
              state.config.tunBypassProcesses.length.toString(),
            ),
          ),
        if (Platform.isMacOS && !BuildCapabilities.usesPacketTunnel)
          IconButton(
            onPressed: state.isTunBusy
                ? null
                : () => showTunDiagnostics(context),
            icon: const Icon(Icons.help_outline),
            tooltip: context.l10n.tunDiagnosticsGuide,
          ),
        if (Platform.isAndroid)
          IconButton(
            onPressed: () => showAndroidVpnAppDialog(context),
            icon: const Icon(Icons.apps_outlined),
            tooltip: context.l10n.vpnApplications(
              state.config.androidVpnPackages.length.toString(),
            ),
          ),
        if (state.isTunBusy)
          const Padding(
            padding: EdgeInsets.all(12),
            child: SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (!BuildCapabilities.usesPacketTunnel)
          Switch(
            value: state.isTunRunning,
            onChanged: state.isRunning && !state.isLocalOnly
                ? (enabled) => toggleTun(context, enabled)
                : null,
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Padding(
          padding: const EdgeInsets.fromLTRB(66, 0, 16, 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _TunDnsQuickSwitcher(state: state),
          ),
        ),
      ],
    );
  }
}

/// Compact 1-click TUN DNS preset switcher shown beneath [_CaptureRow].
class _TunDnsQuickSwitcher extends StatelessWidget {
  const _TunDnsQuickSwitcher({required this.state});

  final ProxyState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final strings = context.l10n;
    final busy = state.isProxyOperationInProgress || state.isTunBusy;
    final fakeIp = state.config.tunFakeIp;
    final currentAddress = state.config.tunDnsServer.trim();
    final currentPreset = TunDnsPreset.fromAddress(currentAddress);

    return MenuAnchor(
      menuChildren: [
        if (fakeIp) ...[
          MenuItemButton(
            onPressed: null,
            leadingIcon: const Icon(Icons.info_outline, size: 18),
            child: Text(strings.tunDnsFakeIpActive),
          ),
          MenuItemButton(
            key: const Key('tun-dns-menu-custom'),
            leadingIcon: const Icon(Icons.tune, size: 18),
            onPressed: busy ? null : () => showConfigDialog(context),
            child: Text(strings.config),
          ),
        ] else ...[
          for (final preset in TunDnsPreset.values)
            MenuItemButton(
              key: Key('tun-dns-menu-${preset.name}'),
              leadingIcon: SizedBox(
                width: 18,
                child: currentPreset == preset
                    ? Icon(Icons.check, size: 18, color: scheme.primary)
                    : null,
              ),
              onPressed: busy
                  ? null
                  : () => selectTunDnsServer(context, preset.address),
              child: preset == TunDnsPreset.defaultFallback
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tunDnsPresetLabel(strings, preset)),
                        Text(
                          strings.tunDnsPresetDefaultChain,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    )
                  : Text(tunDnsPresetLabel(strings, preset)),
            ),
          if (currentPreset == null && currentAddress.isNotEmpty)
            MenuItemButton(
              leadingIcon: SizedBox(
                width: 18,
                child: Icon(Icons.check, size: 18, color: scheme.primary),
              ),
              onPressed: null,
              child: Text(currentAddress),
            ),
          const Divider(height: 1),
          MenuItemButton(
            key: const Key('tun-dns-menu-custom'),
            leadingIcon: const Icon(Icons.edit_outlined, size: 18),
            onPressed: busy ? null : () => showConfigDialog(context),
            child: Text(strings.tunDnsCustom),
          ),
        ],
      ],
      builder: (context, controller, _) => Tooltip(
        message: strings.tunDnsQuickSwitchTooltip,
        child: Material(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(999),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('tun-dns-menu-button'),
            onTap: busy
                ? null
                : () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.dns_outlined,
                    size: 14,
                    color: state.isTunRunning
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'DNS · ${activeTunDnsLabel(strings, state.config)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.tune_rounded,
                    size: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the local proxy listens, and its configuration.
class _LocalProxyRow extends StatelessWidget {
  const _LocalProxyRow({required this.state});

  final ProxyState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lan = !state.isLocalOnly && state.config.allowLan;
    final host = lan ? '0.0.0.0' : '127.0.0.1';
    final row = _PanelRow(
      key: const Key('local-proxy-row'),
      leading: Icon(Icons.settings_ethernet, color: scheme.onSurfaceVariant),
      title: state.isLocalOnly
          ? context.l10n.localOnlyMode
          : context.l10n.localProxy,
      detail: 'socks5://$host:${state.config.localPort}',
      trailing: [
        TextButton(
          onPressed: () => showConfigDialog(context),
          child: Text(context.l10n.config),
        ),
        MenuAnchor(
          menuChildren: [
            if (BuildCapabilities.supportsLocalOnly) ...[
              MenuItemButton(
                leadingIcon: const Icon(Icons.settings_ethernet),
                onPressed: !state.isRunning && canToggleProxy(state)
                    ? () async {
                        if (!await state.start(localOnly: true)) {
                          ToastUtils.showError(
                            state.lastError ?? appStrings.failedToStartProxy2,
                          );
                        }
                      }
                    : null,
                child: Text(context.l10n.startLocalOnly),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.settings_backup_restore),
                onPressed: state.isProxyOperationInProgress || state.isTunBusy
                    ? null
                    : () async {
                        if (await state.stop(restoreSystemSettings: true)) {
                          ToastUtils.showSuccess(
                            appStrings.networkSettingsRestored,
                          );
                        } else {
                          ToastUtils.showError(
                            state.lastError ?? appStrings.failedToStopProxy,
                          );
                        }
                      },
                child: Text(context.l10n.stopAndRestoreNetwork),
              ),
            ],
            MenuItemButton(
              leadingIcon: const Icon(Icons.content_paste_go),
              onPressed: () => importConfigFromClipboard(context),
              child: Text(context.l10n.importFromClipboard),
            ),
            MenuItemButton(
              leadingIcon: const Icon(Icons.ios_share),
              onPressed: () => exportConfigToClipboard(context),
              child: Text(context.l10n.exportToClipboard),
            ),
          ],
          builder: (context, controller, _) => IconButton(
            tooltip: context.l10n.options,
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
            icon: const Icon(Icons.more_vert),
          ),
        ),
      ],
    );
    if (!lan) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: LanProxyLink(port: state.config.localPort),
        ),
      ],
    );
  }
}

/// The way to the galaxy where there is no room to show it: a button that
/// already says how the catalogue is doing.
class _NodeMapButton extends StatelessWidget {
  const _NodeMapButton({required this.nodes, required this.onOpen});

  final List<GalaxyNode> nodes;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = StatusColors.of(context);
    final counts = <NodeHealth, int>{};
    for (final node in nodes) {
      counts.update(node.health, (n) => n + 1, ifAbsent: () => 1);
    }
    return Material(
      key: const Key('open-node-map'),
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.blur_circular,
                  color: scheme.onSecondaryContainer,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      context.l10n.nodeMapTitle,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      nodes.isEmpty
                          ? context.l10n.noNodesHint
                          : _summary(context, nodes),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (nodes.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: SizedBox(
                          height: 5,
                          child: Row(
                            children: [
                              for (final health in NodeHealth.displayOrder)
                                if ((counts[health] ?? 0) > 0)
                                  Expanded(
                                    flex: counts[health]!,
                                    child: Container(
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 1,
                                      ),
                                      color: status.health(health, scheme),
                                    ),
                                  ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.public_outlined, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
