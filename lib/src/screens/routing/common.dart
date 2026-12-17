import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/route_graph.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../services/website_rules.dart';
import '../../widgets/node_badges.dart';
import 'pin_info.dart';

String routeError(AppLocalizations s, WebsiteRuleError error) =>
    switch (error) {
      WebsiteRuleError.invalidRule => s.websiteInvalid,
      WebsiteRuleError.invalidRuleLimit => s.websiteInvalidRuleLimit,
      WebsiteRuleError.ruleLimitReached => s.websiteRuleLimitReached,
      WebsiteRuleError.ruleLimitBelowCount => s.websiteRuleLimitBelowCount,
      WebsiteRuleError.invalidGraph => s.routeInvalidGraph,
      WebsiteRuleError.graphConflict => s.accessConflict,
      WebsiteRuleError.wireMinimum => s.accessMinimum,
      WebsiteRuleError.inUse => s.routeInUse,
      WebsiteRuleError.invalidPolicy => s.routeBadPolicy,
      WebsiteRuleError.notRunning => s.routeStartHint,
      WebsiteRuleError.storage => s.websiteStoreError,
    };

Future<void> reportChange(
  BuildContext context,
  Future<WebsiteRuleError?> result, {
  String? success,
}) async {
  final error = await result;
  if (!context.mounted) return;
  final text = error == null ? success : routeError(context.l10n, error);
  if (text == null) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

String secondsLabel(AppLocalizations s, int seconds) =>
    seconds >= 60 && seconds % 60 == 0
    ? s.routeMinutes(seconds ~/ 60)
    : s.routeSeconds(seconds);

String timeoutLabel(AppLocalizations s, int ms) =>
    ms % 1000 == 0 ? s.routeSeconds(ms ~/ 1000) : s.routeMillis(ms);

String clockLabel(DateTime at) => [
  at.hour,
  at.minute,
  at.second,
].map((v) => v.toString().padLeft(2, '0')).join(':');

String healthText(AppLocalizations s, RouteHealth? value) {
  if (value == null) return s.routeUnknown;
  if (value.probing) return s.routeProbing;
  if (value.queued) return s.routeQueued;
  return switch (value.state) {
    Reachability.unreachable =>
      value.timedOut ? s.routeTimedOut : s.healthUnreachable,
    Reachability.reachable => s.routeReachable,
    Reachability.unknown => s.routeUnknown,
  };
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(
    this.title, {
    super.key,
    this.subtitle,
    this.trailing,
    this.large = false,
  });
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style:
              (large
                      ? theme.textTheme.headlineSmall
                      : theme.textTheme.titleLarge)
                  ?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    if (trailing == null) return label;
    return LayoutBuilder(
      builder: (context, box) {
        final narrow =
            box.maxWidth < 540 ||
            MediaQuery.textScalerOf(context).scale(14) > 18;
        if (narrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [label, const SizedBox(height: 10), trailing!],
          );
        }
        return Row(
          children: [
            Expanded(child: label),
            const SizedBox(width: 12),
            Flexible(
              flex: 1,
              fit: FlexFit.loose,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: trailing!,
              ),
            ),
          ],
        );
      },
    );
  }
}

class RouteSurface extends StatelessWidget {
  const RouteSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

class RouteTag extends StatelessWidget {
  const RouteTag(
    this.text, {
    super.key,
    this.accent = false,
    this.filled = false,
  });
  final String text;
  final bool accent;
  final bool filled;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(7),
        color: filled
            ? scheme.primary
            : accent
            ? scheme.tertiaryContainer
            : scheme.surfaceContainerHighest,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: filled
                ? scheme.onPrimary
                : accent
                ? scheme.onTertiaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class HopLabel extends StatelessWidget {
  const HopLabel(
    this.node,
    this.state, {
    super.key,
    this.subtitle,
    this.bold = true,
    this.pinned = false,
  });
  final NodeTarget node;
  final ProxyState state;
  final String? subtitle;
  final bool bold;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final country = pinCountry(state, pinNode(state, node), node);
    return Row(
      children: [
        CountryFlagBadge(code: country, size: 23),
        const SizedBox(width: 9),
        Expanded(
          child: Tooltip(
            message: '${node.nodeId} · ${node.endpoint.label}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pinned ? node.displayName : node.nodeId,
                  maxLines: pinned ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class HealthLabel extends StatelessWidget {
  const HealthLabel(this.value, {super.key, this.label});
  final RouteHealth? value;
  final String? label;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (color, icon) = switch (value?.state) {
      Reachability.reachable => (
        scheme.brightness == Brightness.dark
            ? Colors.green.shade300
            : Colors.green.shade800,
        Icons.check_circle_outline,
      ),
      Reachability.unreachable => (scheme.error, Icons.cloud_off_outlined),
      _ => (scheme.onSurfaceVariant, Icons.help_outline),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label ?? healthText(context.l10n, value),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}
