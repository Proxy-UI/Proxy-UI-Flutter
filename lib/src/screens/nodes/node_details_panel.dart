import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/country_atlas.dart';
import '../../models/node_health.dart';
import '../../models/node_model.dart';
import '../../models/upstream_endpoint.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../services/build_capabilities.dart';
import '../../theme/app_theme.dart';
import '../../widgets/node_badges.dart';
import '../../widgets/planet_glyph.dart';
import '../proxy_controls.dart';
import '../routing/graph_actions.dart';
import '../routing/route_details.dart';
import '../routing/route_status.dart';
import 'galaxy/galaxy_model.dart';
import 'node_actions.dart';
import 'node_socks5_link.dart';

/// What is known about the selected body: this device, a country, or a node,
/// with the actions that apply to it.
class NodeDetailsPanel extends StatelessWidget {
  const NodeDetailsPanel({
    super.key,
    required this.scene,
    required this.selected,
    required this.actions,
    required this.onSelect,
    required this.onClose,
    this.scrollController,
  });

  /// The whole catalogue's scene, so a node hidden by a filter still has
  /// its details.
  final GalaxyScene scene;
  final String selected;
  final NodeActions actions;
  final ValueChanged<String> onSelect;
  final VoidCallback onClose;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        actions,
        actions.state.websiteRules,
        actions.state.access.choices,
      ]),
      builder: (context, _) => SingleChildScrollView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(20, 16, 12, 20),
        child: _body(),
      ),
    );
  }

  Widget _body() {
    final Widget body;
    if (selected == homeId) {
      body = _HomeDetails(scene: scene, onSelect: onSelect, onClose: onClose);
    } else if (scene.systemOf(selected) case final system?) {
      body = _CountryDetails(
        system: system,
        actions: actions,
        onSelect: onSelect,
        onClose: onClose,
      );
    } else if (scene.planetOf(selected) case final found?) {
      body = _NodeDetails(
        system: found.system,
        planet: found.planet,
        actions: actions,
        onSelect: onSelect,
        onClose: onClose,
      );
    } else {
      body = const SizedBox.shrink();
    }
    return body;
  }
}

String placeName(BuildContext context, String code) => code.isEmpty
    ? context.l10n.galaxyUnlocated
    : countryName(code, Localizations.localeOf(context).languageCode);

class _Header extends StatelessWidget {
  const _Header({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.onClose,
    this.selectableTitle = false,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback onClose;
  final bool selectableTitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 4), child: leading),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              selectableTitle
                  ? SelectableText(title, style: titleStyle, maxLines: 1)
                  : Text(
                      title,
                      style: titleStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: context.l10n.close,
          onPressed: onClose,
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }
}

/// The device in the user's hand, and what it is connected through.
class _HomeDetails extends StatelessWidget {
  const _HomeDetails({
    required this.scene,
    required this.onSelect,
    required this.onClose,
  });

  final GalaxyScene scene;
  final ValueChanged<String> onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ProxyState>();
    final scheme = Theme.of(context).colorScheme;
    final current = scene.current;
    final capture = state.isTunRunning
        ? (Platform.isAndroid || BuildCapabilities.usesPacketTunnel
              ? 'VPN'
              : 'TUN')
        : 'SOCKS5';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          leading: PlanetGlyph(color: scheme.primary, size: 36),
          title: context.l10n.galaxyHome,
          subtitle: state.isRunning
              ? '${context.l10n.connected} · $capture'
              : context.l10n.disconnected,
          onClose: onClose,
        ),
        const SizedBox(height: 16),
        Text(
          state.websiteRules.defaultId == null
              ? context.l10n.homeDetail
              : context.l10n.routeStatsHint,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        _InfoRow(
          label: context.l10n.localPort,
          value: '127.0.0.1:${state.config.localPort}',
        ),
        RouteSummary(state),
        if (state.config.serverHost.isNotEmpty)
          _InfoRow(
            label: state.websiteRules.graphs.isEmpty
                ? context.l10n.server
                : context.l10n.routeBaseServer,
            value: endpointLabel(
              state.config.serverHost,
              state.config.serverPort,
            ),
          ),
        const SizedBox(height: 12),
        if (current != null)
          _NodeRow(
            planet: current.planet,
            onTap: () => onSelect(current.planet.id),
          )
        else
          Text(
            context.l10n.notConnectedHint,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
      ],
    );
  }
}

/// One country: how its nodes are doing, and each of them.
class _CountryDetails extends StatelessWidget {
  const _CountryDetails({
    required this.system,
    required this.actions,
    required this.onSelect,
    required this.onClose,
  });

  final CountrySystem system;
  final NodeActions actions;
  final ValueChanged<String> onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final total = system.planets.length;
    final best = system.bestLatency;
    final nodes = [for (final planet in system.planets) planet.node.node];
    final planets = [...system.planets]
      ..sort((a, b) {
        final byHealth = NodeHealth.displayOrder
            .indexOf(a.node.health)
            .compareTo(NodeHealth.displayOrder.indexOf(b.node.health));
        if (byHealth != 0) return byHealth;
        return (a.node.latencyMs ?? 1 << 30).compareTo(
          b.node.latencyMs ?? 1 << 30,
        );
      });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          leading: CountryFlagBadge(code: system.code, size: 36),
          title: placeName(context, system.code),
          subtitle: [
            if (!system.unknown) system.code,
            context.l10n.regionAvailable(system.available, total),
            if (best != null) context.l10n.bestLatency(best),
          ].join(' · '),
          onClose: onClose,
        ),
        const SizedBox(height: 16),
        _HealthBar(counts: system.counts, total: total),
        const SizedBox(height: 16),
        FilledButton.tonalIcon(
          onPressed: actions.testingMany
              ? null
              : () => actions.testMany(context, nodes),
          icon: actions.testingMany
              ? TestingRing(size: 18, progress: actions.testProgress)
              : const Icon(Icons.network_check),
          label: Text(context.l10n.testRegion),
        ),
        const SizedBox(height: 12),
        for (final planet in planets)
          _NodeRow(planet: planet, onTap: () => onSelect(planet.id)),
      ],
    );
  }
}

/// A stacked bar of a country's nodes by health, with the counts beneath.
class _HealthBar extends StatelessWidget {
  const _HealthBar({required this.counts, required this.total});

  final Map<NodeHealth, int> counts;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusColors.of(context);
    final present = [
      for (final health in NodeHealth.displayOrder)
        if ((counts[health] ?? 0) > 0) health,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 8,
            child: Row(
              children: [
                for (final health in present)
                  Expanded(
                    flex: counts[health]!,
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      color: status.health(health, theme.colorScheme),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            for (final health in present)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PlanetGlyph(
                    color: status.health(health, theme.colorScheme),
                    size: 14,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${healthLabel(context, health)} ${counts[health]}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// A node as one row: its health, address and latency.
class _NodeRow extends StatelessWidget {
  const _NodeRow({required this.planet, required this.onTap});

  final NodePlanet planet;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final node = planet.node;
    final color = StatusColors.of(context)
        .health(node.health, theme.colorScheme);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
        child: Row(
          children: [
            PlanetGlyph(color: color, size: 22, ring: node.current),
            const SizedBox(width: 10),
            Expanded(
              child: NodeAddressText(
                node.node.addr,
                quic: context.watch<ProxyState>().quicSupportOf(node.node),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  fontWeight: node.current ? FontWeight.w600 : null,
                ),
              ),
            ),
            if (node.current) ...[
              Icon(Icons.link, size: 16, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
            ],
            Text(
              node.health.isAvailable && node.latencyMs != null
                  ? latencyText(
                      context,
                      node.latencyMs!,
                      overQuic: node.overQuic,
                    )
                  : quicFailureText(
                      context,
                      node.health,
                      overQuic: node.overQuic,
                    ),
              style: theme.textTheme.labelMedium?.copyWith(
                color: node.health.isAvailable
                    ? theme.colorScheme.onSurface
                    : color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.my_location_outlined,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

/// One node: where it is, how it answered, and what can be done with it.
class _NodeDetails extends StatelessWidget {
  const _NodeDetails({
    required this.system,
    required this.planet,
    required this.actions,
    required this.onSelect,
    required this.onClose,
  });

  final CountrySystem system;
  final NodePlanet planet;
  final NodeActions actions;
  final ValueChanged<String> onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ProxyState>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final node = planet.node;
    final info = node.node;
    final carrier = actions.carrierFor(info);
    final store = state.websiteRules;
    final single = store.supportsGraphActions && store.traffic.value.usesGraphs;
    final candidate = state.endpointOf(info, carrier);
    final verification = state.verificationFor(info, carrier);
    final color = StatusColors.of(context)
        .health(state.healthOf(info, carrier), scheme);
    final switching = actions.isSwitching(info);
    final testing = state.isVerifyingNode(info, carrier);
    final endpoint = info.endpoint;
    final quicPort = endpoint?.isQuic == false
        ? state.quicSupportOf(info).port
        : null;
    // Where the node serves both, each carrier shows its own result and the
    // one picked is what the buttons below use.
    final both = state.servesBothCarriers(info);
    final restartsTun = actions.restartsTun(info);
    final switchError = actions.switchError(info);
    final drift =
        verification != null && verification.disagreesWith(info.country);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          leading: PlanetGlyph(color: color, size: 36, ring: node.current),
          title: node.host,
          selectableTitle: true,
          // "TCP 1081 · QUIC 10811", the way a protocol and port are usually
          // written: every endpoint the node serves, its own address first.
          subtitle: [
            if (endpoint != null)
              '${endpoint.transport.label} ${endpoint.port}',
            if (quicPort != null) '${UpstreamTransport.quic.label} $quicPort',
            placeName(context, system.code),
          ].join(' · '),
          onClose: onClose,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ActionChip(
              avatar: CountryFlagBadge(code: system.code, size: 18),
              label: Text(placeName(context, system.code)),
              onPressed: () => onSelect(system.id),
            ),
            if (!both)
              HealthChip(
                health: node.health,
                latencyMs: node.latencyMs,
                overQuic: node.overQuic,
              ),
          ],
        ),
        if (both) ...[
          const SizedBox(height: 12),
          _CarrierTiles(
            node: info,
            actions: actions,
            enabled: !actions.testingMany && !switching,
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: !single && actions.inUse(info)
                  ? FilledButton.tonalIcon(
                      onPressed: null,
                      icon: const Icon(Icons.check),
                      label: Text(context.l10n.nodeInUse),
                    )
                  : FilledButton.icon(
                      key: const Key('node-connect'),
                      onPressed: actions.canConnect(info, single: single)
                          ? () => actions.connect(context, info, single: single)
                          : null,
                      icon: switching
                          ? SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: scheme.onPrimary,
                              ),
                            )
                          : Icon(
                              restartsTun
                                  ? Icons.restart_alt
                                  : Icons.power_settings_new,
                            ),
                      label: Text(
                        single
                            ? context.l10n.routeSingle
                            : both && !actions.automaticFor(info)
                            ? context.l10n.connectOver(carrier.label)
                            : context.l10n.nodeConnect,
                      ),
                    ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: testing ? null : () => actions.test(context, info),
              icon: testing
                  ? const TestingRing(size: 18)
                  : const Icon(Icons.speed),
              label: Text(context.l10n.testLabel),
            ),
            // Both put the node on the clipboard, in two shapes.
            MenuAnchor(
              menuChildren: [
                MenuItemButton(
                  leadingIcon: const Icon(Icons.copy),
                  onPressed: () => actions.copyAddress(context, info),
                  child: Text(context.l10n.copyAddress),
                ),
                MenuItemButton(
                  leadingIcon: const Icon(Icons.ios_share),
                  onPressed: () => actions.export(context, info),
                  child: Text(context.l10n.exportToClipboard),
                ),
              ],
              builder: (context, controller, _) => IconButton(
                tooltip: context.l10n.copy,
                onPressed: () =>
                    controller.isOpen ? controller.close() : controller.open(),
                icon: const Icon(Icons.more_vert),
              ),
            ),
          ],
        ),
        if (store.supportsGraphActions && candidate != null) ...[
          const SizedBox(height: 8),
          PromoteNode(
            state: state,
            node: NodeTarget(info.nodeId, candidate),
            enabled: !store.isBusy && !actions.isSwitchingAny,
            onPromoted: actions.onGraph,
          ),
          if (single)
            Text(
              context.l10n.routeSingleHint,
              style: theme.textTheme.bodySmall,
            ),
          if (store.graphsPaused) ResumeGraphs(store),
        ],
        RouteSummary(state, node: info),
        // Said before the click: TUN routes are built around the current
        // host, so outside Windows another host means restarting capture.
        if (restartsTun && !switching) ...[
          const SizedBox(height: 10),
          Row(
            key: const Key('node-switch-restarts-tun'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.restart_alt, size: 16, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tunRestartNotice(
                    context,
                    context.l10n.switchRestartsTun(captureName),
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (switchError != null) ...[
          const SizedBox(height: 12),
          _Notice(
            key: const Key('node-switch-error'),
            icon: Icons.error_outline,
            color: scheme.errorContainer,
            onColor: scheme.onErrorContainer,
            text: switchError,
          ),
        ],
        const SizedBox(height: 16),
        _InfoRow(
          label: context.l10n.nodeAddress,
          value: candidate?.label ?? info.addr,
        ),
        if (verification?.egressIp.isNotEmpty ?? false)
          _InfoRow(
            label: context.l10n.nodeEgressIp,
            value: verification!.egressIp,
          ),
        // The tiles already say both for each carrier.
        if (!both) ...[
          _InfoRow(
            label: context.l10n.latency,
            value: node.latencyMs == null
                ? context.l10n.nA
                : '${carrier.label} · '
                      '${context.l10n.latencyValue(node.latencyMs!)}',
          ),
          _InfoRow(
            label: context.l10n.nodeChecked,
            value: verification == null
                ? context.l10n.nodeNeverTested
                : timeAgo(context, verification.checkedAt),
          ),
        ],
        _InfoRow(
          label: context.l10n.nodeLastSeen,
          value: info.lastSeen.millisecondsSinceEpoch == 0
              ? context.l10n.nA
              : timeAgo(context, info.lastSeen),
        ),
        if (info.nodeId.isNotEmpty && info.nodeId != info.addr)
          _InfoRow(label: context.l10n.nodeId, value: info.nodeId),
        if (info.country.isNotEmpty || info.region.isNotEmpty)
          _InfoRow(
            label: context.l10n.nodeCatalogueRegion,
            value: [
              info.country,
              info.region,
            ].where((part) => part.isNotEmpty).join(' · '),
          ),
        NodeSocks5Link(node: info),
        if (drift) ...[
          const SizedBox(height: 12),
          _Notice(
            icon: Icons.wrong_location_outlined,
            color: scheme.tertiaryContainer,
            onColor: scheme.onTertiaryContainer,
            text: context.l10n.egressDiffers(
              verification.countryCode,
              info.country,
            ),
          ),
        ],
        if (verification != null &&
            !verification.isVerified &&
            (verification.error?.isNotEmpty ?? false)) ...[
          const SizedBox(height: 12),
          _Notice(
            icon: Icons.cloud_off,
            color: scheme.errorContainer,
            onColor: scheme.onErrorContainer,
            text: verification.error!.trim(),
          ),
        ],
      ],
    );
  }
}

/// TCP or QUIC for every test and connection made from the node map where a
/// node serves both: [ProxyState.preferredCarrier].
class CarrierChoice extends StatelessWidget {
  const CarrierChoice({super.key, required this.actions, this.enabled = true});
  final NodeActions actions;

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ProxyState>();
    return Tooltip(
      message: context.l10n.carrierChoice,
      child: SegmentedButton<UpstreamTransport>(
        showSelectedIcon: false,
        style: const ButtonStyle(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        segments: [
          for (final carrier in UpstreamTransport.values)
            ButtonSegment(value: carrier, label: Text(carrier.label)),
        ],
        selected: {state.preferredCarrier},
        onSelectionChanged: enabled
            ? (selection) => actions.chooseCarrier(selection.single)
            : null,
      ),
    );
  }
}

/// A node's two carriers side by side, each with how it last answered over
/// it. A manual choice on this panel belongs to the selected node.
class _CarrierTiles extends StatelessWidget {
  const _CarrierTiles({
    required this.node,
    required this.actions,
    required this.enabled,
  });
  final NodeActions actions;

  final NodeInfo node;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final automatic = actions.automaticFor(node);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (actions.canChooseAutomatic(node))
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ChoiceChip(
              label: Text(context.l10n.routeAutomatic),
              selected: automatic,
              onSelected: enabled ? (_) => actions.chooseAutomatic(node) : null,
            ),
          ),
        Row(
          children: [
            for (final carrier in UpstreamTransport.values) ...[
              if (carrier != UpstreamTransport.values.first)
                const SizedBox(width: 8),
              Expanded(
                child: _CarrierTile(
                  node: node,
                  carrier: carrier,
                  selected: !automatic && actions.carrierFor(node) == carrier,
                  onTap: enabled
                      ? () => actions.chooseCarrier(carrier, node: node)
                      : null,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _CarrierTile extends StatelessWidget {
  const _CarrierTile({
    required this.node,
    required this.carrier,
    required this.selected,
    required this.onTap,
  });

  final NodeInfo node;
  final UpstreamTransport carrier;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ProxyState>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final health = state.healthOf(node, carrier);
    final latency = state.latencyOf(node, carrier);
    final verification = state.verificationFor(node, carrier);
    final port = state.endpointOf(node, carrier)?.port;
    final color = StatusColors.of(context).health(health, scheme);
    final ordinary = state.isRunning
        ? state.access.snapshot?.ordinary(state.configuredEndpoint)
        : null;
    final path = ordinary?.candidates
        .where(
          (p) =>
              p.pin.nodeId == node.nodeId &&
              p.pin.endpoint.host == node.host &&
              p.pin.endpoint.transport == carrier &&
              p.pin.endpoint.port == port,
        )
        .firstOrNull;
    final wires = state.isRunning
        ? state.access.snapshot?.openWires(
                state.endpointOf(node, carrier),
                path,
              ) ??
              ''
        : '';
    final inUse =
        wires.isNotEmpty ||
        (!state.websiteRules.supportsGraphEditor &&
            state.isRunning &&
            state.isInUse(node, carrier));
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        key: Key('carrier-${carrier.name}'),
        color: selected
            ? scheme.secondaryContainer
            : scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 1.4 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      carrier.label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
                    ),
                    if (port != null) ...[
                      const SizedBox(width: 6),
                      Text('$port', style: muted),
                    ],
                    const Spacer(),
                    if (inUse)
                      Tooltip(
                        message: context.l10n.nodeInUse,
                        child: Icon(
                          Icons.link,
                          size: 16,
                          color: scheme.primary,
                        ),
                      ),
                  ],
                ),
                if (wires.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(wires, style: theme.textTheme.labelMedium),
                ],
                if (path != null) ...[
                  const SizedBox(height: 4),
                  if (path == ordinary?.choice)
                    Text(context.l10n.routeNext, style: muted),
                  Text(v3Label(context.l10n, path), style: muted),
                ],
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (health == NodeHealth.testing)
                      TestingRing(size: 12, strokeWidth: 1.6, color: color)
                    else
                      PlanetGlyph(color: color, size: 12),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        health.isAvailable && latency != null
                            ? '${healthLabel(context, health)} · '
                                  '${latencyText(context, latency)}'
                            : healthLabel(context, health),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  verification == null
                      ? context.l10n.nodeNeverTested
                      : timeAgo(context, verification.checkedAt),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              maxLines: 1,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.icon,
    required this.color,
    required this.onColor,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final Color onColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: onColor),
          const SizedBox(width: 10),
          Expanded(
            // The OS error is often the last line of a nested native error.
            // The details panel already scrolls, even on narrow screens.
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: onColor),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: context.l10n.copy,
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
            icon: Icon(Icons.copy, size: 14, color: onColor),
          ),
        ],
      ),
    );
  }
}
