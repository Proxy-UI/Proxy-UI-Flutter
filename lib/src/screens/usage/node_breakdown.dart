import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/traffic_usage.dart';
import '../../widgets/node_badges.dart';
import 'common.dart';
import 'overview.dart';

class DayPicker extends StatelessWidget {
  const DayPicker({
    super.key,
    required this.series,
    required this.selected,
    required this.select,
  });

  final List<UsagePoint> series;
  final int selected;
  final ValueChanged<int> select;

  Future<void> _calendar(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      firstDate: series.first.date,
      lastDate: series.last.date,
      initialDate: series[selected].date,
      currentDate: series.last.date,
    );
    if (picked == null || !context.mounted) return;
    final date = DateTime.utc(picked.year, picked.month, picked.day);
    select(date.difference(series.first.date).inDays);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final today = selected == series.length - 1;
    final date = MaterialLocalizations.of(context)
        .formatMediumDate(series[selected].date);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: s.usagePrevious,
          icon: const Icon(Icons.chevron_left_rounded),
          onPressed: selected == 0 ? null : () => select(selected - 1),
        ),
        Tooltip(
          message: s.usageSelectDate,
          child: TextButton.icon(
            icon: const Icon(Icons.calendar_today_outlined, size: 17),
            onPressed: () => _calendar(context),
            label: Text(date),
          ),
        ),
        IconButton(
          tooltip: s.usageNext,
          icon: const Icon(Icons.chevron_right_rounded),
          onPressed: today ? null : () => select(selected + 1),
        ),
        if (!today)
          TextButton(
            onPressed: () => select(series.length - 1),
            child: Text(s.usageToday),
          ),
      ],
    );
  }
}

class NodeBreakdown extends StatelessWidget {
  const NodeBreakdown({
    super.key,
    required this.report,
    required this.selected,
    required this.byDay,
    required this.select,
    required this.setByDay,
  });

  final UsageReport report;
  final int selected;
  final bool byDay;
  final ValueChanged<int> select;
  final ValueChanged<bool> setByDay;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final point = report.series[selected];
    final rows = report.ranking(byDay ? point.date : null);
    final volume = byDay ? point.volume : report.total;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.crossAxisExtent >= 636 &&
            MediaQuery.textScalerOf(context).scale(14) < 19;
        final title = Text(
          s.usageNodes,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        );
        final toggle = SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: true, label: Text(s.usageDay)),
            ButtonSegment(value: false, label: Text(s.usagePeriod)),
          ],
          selected: {byDay},
          onSelectionChanged: (values) => setByDay(values.single),
        );
        final interval = byDay
            ? DayPicker(
                series: report.series,
                selected: selected,
                select: select,
              )
            : Text(
                rangeLabel(report.series),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontFeatures: tabular,
                ),
              );
        return SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(
                  top: wide ? 22 : 14,
                  bottom: wide ? 12 : 6,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      runSpacing: 8,
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [title, if (wide) interval, toggle],
                    ),
                    if (!wide)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            interval,
                            Text(
                              usageBytes(volume.total),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                fontFeatures: tabular,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            DecoratedSliver(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(20),
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: wide ? 24 : 16,
                        vertical: wide ? 16 : 12,
                      ),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          if (wide)
                            Text(
                              usageBytes(volume.total),
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                fontFeatures: tabular,
                              ),
                            ),
                          UsageSplit(volume),
                        ],
                      ),
                    ),
                  ),
                  if (rows.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        child: Text(
                          byDay ? s.usageQuietDay : s.usageQuietPeriod,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  else ...[
                    if (wide) const SliverToBoxAdapter(child: _Columns()),
                    SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final entry = rows[index];
                        return _NodeRow(
                          node: entry.key,
                          volume: entry.value,
                          share: entry.value.total / volume.total,
                          wide: wide,
                          onTap: () => showDialog<void>(
                            context: context,
                            builder: (_) => _NodeDialog(
                              node: entry.key,
                              total: report.totals[entry.key]!,
                              series: report.seriesFor(entry.key),
                              initial: selected,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Columns extends StatelessWidget {
  const _Columns({this.node, this.volume, this.share});

  final Widget? node;
  final Volume? volume;
  final double? share;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.l10n;
    final v = volume;
    final style = v == null
        ? theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          )
        : theme.textTheme.bodyMedium?.copyWith(fontFeatures: tabular);
    Widget cell(String text, {bool bold = false}) => SizedBox(
      width: MediaQuery.sizeOf(context).width < 900 ? 88 : 112,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Text(
          text,
          style: bold ? style?.copyWith(fontWeight: FontWeight.w700) : style,
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 24,
        vertical: v == null ? 10 : 17,
      ),
      child: Row(
        children: [
          Expanded(flex: 4, child: node ?? Text(s.usageNode, style: style)),
          const SizedBox(width: 18),
          Expanded(
            flex: 3,
            child: share == null
                ? Text(s.usageShare, style: style)
                : _Share(share!),
          ),
          cell(v == null ? s.usageDownload : usageBytes(v.download)),
          cell(v == null ? s.usageUpload : usageBytes(v.upload)),
          cell(v == null ? s.usageTotal : usageBytes(v.total), bold: v != null),
          SizedBox(
            width: 28,
            child: v == null
                ? null
                : Icon(
                    Icons.chevron_right_rounded,
                    color: theme.colorScheme.onSurfaceVariant,
                    size: 18,
                  ),
          ),
        ],
      ),
    );
  }
}

class _Share extends StatelessWidget {
  const _Share(this.value);
  final double value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = value < .001
        ? '<0.1%'
        : '${(value * 100).toStringAsFixed(1)}%';
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: ColoredBox(
              color: theme.colorScheme.surfaceContainerHighest,
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: value,
                  child: Container(height: 6, color: theme.colorScheme.primary),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 54,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontFeatures: tabular,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _NodeRow extends StatelessWidget {
  const _NodeRow({
    required this.node,
    required this.volume,
    required this.share,
    required this.wide,
    required this.onTap,
  });
  final UsageNode node;
  final Volume volume;
  final double share;
  final bool wide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = nodeTitle(context, node);
    final label = Row(
      children: [
        CountryFlagBadge(code: node.country, size: 32),
        const SizedBox(width: 12),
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
              if (node.address.isNotEmpty && title != node.address)
                Text(
                  node.address,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    return Column(
      children: [
        Divider(indent: wide ? 24 : 16, endIndent: wide ? 24 : 16),
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: wide
                ? _Columns(node: label, volume: volume, share: share)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(flex: 2, child: label),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FittedBox(
                                alignment: Alignment.centerRight,
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  usageBytes(volume.total),
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: tabular,
                                  ),
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _Share(share),
                        const SizedBox(height: 6),
                        UsageSplit(volume),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _NodeDialog extends StatefulWidget {
  const _NodeDialog({
    required this.node,
    required this.series,
    required this.total,
    required this.initial,
  });
  final UsageNode node;
  final List<UsagePoint> series;
  final Volume total;
  final int initial;

  @override
  State<_NodeDialog> createState() => _NodeDialogState();
}

class _NodeDialogState extends State<_NodeDialog> {
  late int selected = widget.initial;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final point = widget.series[selected];
    final title = nodeTitle(context, widget.node);
    void pick(int index) => setState(() => selected = index);
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      constraints: const BoxConstraints(maxWidth: 840),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CountryFlagBadge(code: widget.node.country, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      if (widget.node.address.isNotEmpty &&
                          title != widget.node.address)
                        SelectableText(
                          widget.node.address,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: s.usageClose,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 16),
            UsageOverview(
              series: widget.series,
              total: widget.total,
              selected: selected,
              select: pick,
            ),
            const SizedBox(height: 12),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 6,
              children: [
                DayPicker(
                  series: widget.series,
                  selected: selected,
                  select: pick,
                ),
                UsageSplit(point.volume),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
