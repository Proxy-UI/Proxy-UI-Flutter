import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/country_atlas.dart';
import '../../models/traffic_usage.dart';

const tabular = [FontFeature.tabularFigures()];

String usageBytes(int bytes, {bool compact = false}) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB', 'EB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = unit == 0 || value >= 100
      ? 0
      : compact || value >= 10
      ? 1
      : 2;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

String dayLabel(DateTime day) => '${day.month}/${day.day}';

String rangeLabel(List<UsagePoint> series) =>
    '${dayLabel(series.first.date)} – ${dayLabel(series.last.date)}';

String nodeTitle(BuildContext context, UsageNode node) {
  if (node.address.isEmpty) return context.l10n.usageOther;
  final place = countryName(
    node.country,
    Localizations.localeOf(context).languageCode,
  );
  final alias = node.id != node.address ? node.id : '';
  if (place.isEmpty) return alias.isEmpty ? node.address : alias;
  return alias.isEmpty ? place : '$place · $alias';
}

/// Keep the two series independently recognizable with every appearance seed.
Color uploadColor(ColorScheme scheme) {
  final dark = scheme.brightness == Brightness.dark;
  final hue = HSLColor.fromColor(scheme.primary).hue;
  if (hue > 115 && hue < 220) {
    return dark ? const Color(0xffffc080) : const Color(0xffb66016);
  }
  return dark ? const Color(0xff67d5c1) : const Color(0xff008978);
}

class ColorKey extends StatelessWidget {
  const ColorKey(this.color, this.label, {super.key, this.value});

  final Color color;
  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          child: const SizedBox.square(dimension: 9),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (value != null) ...[
          const SizedBox(width: 6),
          Text(
            value!,
            style: theme.textTheme.labelLarge?.copyWith(
              fontFeatures: tabular,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }
}

class UsageSplit extends StatelessWidget {
  const UsageSplit(this.value, {super.key});

  final Volume value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 16,
      runSpacing: 6,
      children: [
        ColorKey(
          scheme.primary,
          context.l10n.usageDownload,
          value: usageBytes(value.download),
        ),
        ColorKey(
          uploadColor(scheme),
          context.l10n.usageUpload,
          value: usageBytes(value.upload),
        ),
      ],
    );
  }
}
