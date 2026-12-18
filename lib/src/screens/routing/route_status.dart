import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/adaptive_access.dart';
import '../../models/route_graph.dart';
import '../../providers/proxy_provider.dart';
import '../../services/adaptive_access.dart';

String qualityLabel(
  AppLocalizations s,
  ForwardingQuality quality,
  bool skipsIsolated,
) => switch (quality) {
  ForwardingQuality.healthy => s.accessHealthy,
  ForwardingQuality.degraded => s.accessDegraded,
  ForwardingQuality.isolated =>
    skipsIsolated ? s.accessIsolated : s.accessWouldIsolate,
  ForwardingQuality.halfOpen => s.accessTrial,
  ForwardingQuality.unknown => s.routeUnknown,
};

String accessReason(AppLocalizations s, String reason) => switch (reason) {
  'higher_version' => s.accessHigher,
  'preferred_quic' => s.accessPreferQuic,
  'alternative_isolated' => s.accessAvoid,
  'alternative_degraded' => s.accessBetter,
  'alternative_unavailable' => s.accessFailover,
  'faster_response' => s.accessFaster,
  'management_binding' => s.accessBound,
  'saved_order' => s.accessOrder,
  'no_candidate' => s.accessUnavailable,
  _ => s.routeUnknown,
};

/// A previous release could save "Prefer v3" as "Require v3". The file
/// cannot tell which users intended a restriction. Review the exact pins
/// once, without resetting any authenticated version minimum.
class RouteRepair extends StatelessWidget {
  const RouteRepair({super.key, required this.state, this.graph});
  final ProxyState state;
  final RouteGraph? graph;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final access = state.access;
    final view = access.snapshot;
    if (view == null || state.config.secureTransport) {
      return const SizedBox.shrink();
    }
    final target = graph;
    final id = target?.id;
    if (target != null) {
      if (view.decision(target) == null) return const SizedBox.shrink();
    } else {
      final anchor = state.configuredEndpoint;
      final first = view.selection(null)?.candidates.firstOrNull;
      if (anchor == null ||
          first == null ||
          !sameSocket(anchor, first.pin.endpoint)) {
        return const SizedBox.shrink();
      }
    }
    final pins = view.repairable(id);
    if (pins.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final title = target?.name ?? s.accessUpstream;
    return Container(
      key: ValueKey(('recover', id)),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 8, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: scheme.errorContainer.withValues(alpha: .6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$title · ${view.running ? s.routeVersionBlocked : s.routeOlderSetting}',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: scheme.onErrorContainer),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: access.busy
                  ? null
                  : () async {
                      final allowed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(s.routeRecover),
                          scrollable: true,
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.routeRecoverHint),
                              const SizedBox(height: 14),
                              for (final pin in pins)
                                Text(
                                  '${pin.endpoint.transport.label} · ${pin.endpoint.address}',
                                ),
                            ],
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: Text(s.cancel),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: Text(s.routeRecover),
                            ),
                          ],
                        ),
                      );
                      if (allowed != true || !context.mounted) return;
                      final error = await access.apply(view.repair(id, pins));
                      if (error == AccessFailure.conflict) await access.read();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              error == null
                                  ? s.routeRecovered
                                  : accessError(s, error),
                            ),
                          ),
                        );
                      }
                    },
              icon: const Icon(Icons.restore, size: 18),
              label: Text(s.routeRecover),
            ),
          ),
        ],
      ),
    );
  }
}

String v3Label(AppLocalizations s, AccessPath path) =>
    switch (path.forwardingCheck) {
      ForwardingCheck.pending => s.routeCheckExit,
      ForwardingCheck.confirmed => s.routeExitConfirmed,
      ForwardingCheck.noExit => s.routeNoExit,
      ForwardingCheck.noReply when path.wire == 'legacy' =>
        s.routeExitCompatible,
      _ => switch (path.v3Supported) {
        true => s.routeV3Supported,
        false => s.routeV3Unsupported,
        null => s.routeV3Unconfirmed,
      },
    };

String? blockedLabel(
  AppLocalizations s,
  AccessPath path, {
  required bool skipIsolated,
}) {
  if (path.identityFailure) return s.accessAuth;
  if (path.reachable == false) return s.healthUnreachable;
  if (path.serviceUnavailable) {
    if (path.forwardingCheck == ForwardingCheck.noExit) return s.routeNoExit;
    if (path.v3Supported == false) return s.routeV3Unsupported;
    if (path.forwardingCheck == ForwardingCheck.noReply) {
      return path.legacyLocked ? s.routeExitLocked : s.routeExitRequiresV3;
    }
    return s.routeNoForwarding;
  }
  if (skipIsolated && path.quality == ForwardingQuality.isolated) {
    return s.accessIsolated;
  }
  return null;
}
