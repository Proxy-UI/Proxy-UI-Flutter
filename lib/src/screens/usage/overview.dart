import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/traffic_usage.dart';
import 'common.dart';
import 'usage_chart.dart';

class UsageOverview extends StatelessWidget {
  const UsageOverview({
    super.key,
    required this.series,
    required this.total,
    required this.selected,
    required this.select,
    this.empty = false,
  });

  final List<UsagePoint> series;
  final Volume total;
  final int selected;
  final ValueChanged<int> select;
  final bool empty;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chart = empty
        ? const _NoHistory()
        : UsageChart(series: series, selected: selected, select: select);
    return Card(
      child: LayoutBuilder(
        builder: (context, box) {
          final wide =
              box.maxWidth >= 636 &&
              MediaQuery.textScalerOf(context).scale(14) < 20;
          final summary = _Summary(series: series, total: total, wide: wide);
          if (!wide) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [summary, const SizedBox(height: 18), chart],
              ),
            );
          }
          return Row(
            children: [
              Container(
                width: (box.maxWidth * .3).clamp(238, 328),
                constraints: const BoxConstraints(minHeight: 284),
                padding: EdgeInsets.all(box.maxWidth < 760 ? 20 : 26),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      scheme.primaryContainer.withValues(alpha: .72),
                      scheme.secondaryContainer.withValues(alpha: .32),
                    ],
                  ),
                ),
                child: summary,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 26,
                    vertical: 16,
                  ),
                  child: chart,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({
    required this.series,
    required this.total,
    required this.wide,
  });
  final List<UsagePoint> series;
  final Volume total;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final type = theme.textTheme;
    final s = context.l10n;
    final parts = usageBytes(total.total).split(' ');
    final average = usageBytes(total.total ~/ series.length);
    Widget metric(Color color, String label, int bytes) => Row(
      children: [
        ColorKey(color, label),
        const SizedBox(width: 8),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              usageBytes(bytes),
              style: type.titleSmall?.copyWith(fontFeatures: tabular),
            ),
          ),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              s.usageTotal,
              style: type.titleSmall?.copyWith(color: scheme.onSurface),
            ),
            Text(
              rangeLabel(series),
              style: type.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFeatures: tabular,
              ),
            ),
          ],
        ),
        SizedBox(height: wide ? 10 : 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: parts.first,
                  style: (wide ? type.displayMedium : type.displaySmall)
                      ?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1.5,
                        fontFeatures: tabular,
                      ),
                ),
                TextSpan(
                  text: ' ${parts.last}',
                  style: type.titleLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (wide) ...[
          const SizedBox(height: 4),
          Text(
            '${s.usagePerDay}  $average',
            style: type.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontFeatures: tabular,
            ),
          ),
          const SizedBox(height: 26),
          _Proportion(total),
          const SizedBox(height: 17),
          metric(scheme.primary, s.usageDownload, total.download),
          const SizedBox(height: 9),
          metric(uploadColor(scheme), s.usageUpload, total.upload),
        ] else ...[
          const SizedBox(height: 10),
          UsageSplit(total),
          const SizedBox(height: 12),
          _Proportion(total),
        ],
      ],
    );
  }
}

class _Proportion extends StatelessWidget {
  const _Proportion(this.value);
  final Volume value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: ColoredBox(
        color: value.total == 0 ? scheme.outlineVariant : uploadColor(scheme),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: value.total == 0 ? 0 : value.download / value.total,
            child: Container(height: 7, color: scheme.primary),
          ),
        ),
      ),
    );
  }
}

class _NoHistory extends StatelessWidget {
  const _NoHistory();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              backgroundColor: scheme.primaryContainer,
              radius: 26,
              child: Icon(
                Icons.insert_chart_outlined_rounded,
                size: 28,
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              context.l10n.usageNoData,
              style: text.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.usageNoDataHelp,
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
