import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/adaptive_access.dart';
import '../../models/route_graph.dart';
import '../../models/route_traffic.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../services/adaptive_access.dart';
import 'access_panel.dart';
import 'common.dart';

String accessEndpoint(NodeTarget pin) =>
    '${pin.endpoint.transport.label} ${pin.endpoint.port}';

/// A missing decision for a known policy is not an ordered fallback chain.
String? accessWarning(
  AppLocalizations s,
  AdaptiveAccess access,
  RouteGraph graph,
) {
  if (access.isUnconfirmed(graph.id)) return s.accessStatusUnknown;
  return access.needsReview(graph) ? s.accessUnbound : null;
}

/// Show exactly what the native engine predicts. Old connections remain
/// attributed to their original pins even after a different path wins.
class AutomaticRoutes extends StatelessWidget {
  const AutomaticRoutes({
    super.key,
    required this.state,
    required this.decision,
    required this.flows,
    required this.enabled,
    this.compact = false,
  });

  final ProxyState state;
  final AccessSelection decision;
  final GraphTraffic? flows;
  final bool enabled;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final choice = enabled ? decision.choice : null;
    Widget card(AccessPath path) => _Path(
      state: state,
      path: path,
      chosen: choice == path,
      counts: flows?.at(path.pin),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (enabled) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                choice == null ? Icons.cloud_off : Icons.route_outlined,
                color: choice == null ? scheme.error : scheme.primary,
                size: 20,
              ),
              Text(
                choice == null
                    ? s.accessUnavailable
                    : '${s.routeNext} · ${accessEndpoint(choice.pin)}',
                style: theme.textTheme.titleMedium,
              ),
              if (choice != null)
                Text(
                  accessReason(s, decision.reason),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ] else
          Text(
            state.websiteRules.graphsPaused ? s.accessPaused : s.routeOffline,
          ),
        for (final (i, tier) in decision.tiers.indexed) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(s.routeTier(i + 1), style: theme.textTheme.titleSmall),
              if (tier.length > 1) RouteTag(s.routeSameTier, accent: true),
              Text(
                s.routePathCount(tier.length),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          // AlertDialog requests intrinsic sizes before assigning a width.
          if (compact)
            for (final path in tier) card(path)
          else
            LayoutBuilder(
              builder: (context, box) {
                final minWidth =
                    MediaQuery.textScalerOf(context).scale(14) * 17;
                final columns = ((box.maxWidth + 8) / (minWidth + 8))
                    .floor()
                    .clamp(1, tier.length);
                final width = (box.maxWidth - 8 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 8,
                  children: [
                    for (final path in tier)
                      SizedBox(width: width, child: card(path)),
                  ],
                );
              },
            ),
        ],
      ],
    );
  }
}

class _Path extends StatelessWidget {
  const _Path({
    required this.state,
    required this.path,
    required this.chosen,
    required this.counts,
  });

  final ProxyState state;
  final AccessPath path;
  final bool chosen;
  final RouteCounts? counts;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final blocked =
        path.identityFailure ||
        path.quality == ForwardingQuality.isolated ||
        path.reachable == false;
    final quality = path.identityFailure
        ? s.accessAuth
        : '${s.accessTraffic} · ${qualityLabel(s, path.quality, true)}';
    final volume = counts;
    return Container(
      key: ValueKey(path.pin.key),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: chosen
            ? scheme.primaryContainer.withValues(alpha: .45)
            : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: chosen ? scheme.primary : scheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (chosen) RouteTag(s.routeNext, filled: true),
              Text(accessEndpoint(path.pin), style: theme.textTheme.titleSmall),
              if (blocked) RouteTag(s.routeSkipped),
              if (volume != null && volume.open > 0)
                Text(
                  '${s.routeInUseNow} · ${volume.open}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          HopLabel(
            path.pin,
            state,
            pinned: true,
            bold: false,
            subtitle: path.pin.displayName == path.pin.endpoint.address
                ? null
                : path.pin.endpoint.address,
          ),
          const SizedBox(height: 6),
          // A relay can negotiate v3 for management while the exit still
          // requires legacy sessions. Neither describes the entry carrier.
          if (path.wire != null || path.controlWire != null) ...[
            Text(
              [
                if (path.wire case final wire?) '${s.accessWire} $wire',
                if (path.controlWire case final control?)
                  '${s.accessControl} $control',
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
          ],
          Text(
            [
              quality,
              if (path.congested) s.accessCongested,
              if (path.p90 case final p90?) 'P90 ${s.routeMillis(p90)}',
              if (path.failures > 0) '${s.accessTimeouts} ${path.failures}',
              if (path.retry case final wait?)
                '${s.accessRetry} ${s.routeSeconds((wait / 1000).ceil())}',
            ].join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(
              color: blocked ? scheme.error : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${s.accessCheck} · ${switch (path.reachable) {
                  true => s.routeReachable,
                  false => s.healthUnreachable,
                  null => s.routeUnknown,
                }}',
                style: theme.textTheme.labelSmall,
              ),
              if (volume != null)
                Text(
                  s.routeStats(volume.routes, volume.open),
                  style: theme.textTheme.labelSmall,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
