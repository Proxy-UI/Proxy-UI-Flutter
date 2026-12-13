import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/traffic_usage.dart';
import 'common.dart';

/// The plot is static. Pointer movement updates the preview only when crossing
/// a day boundary. Selection also drives the node table below it.
class UsageChart extends StatefulWidget {
  const UsageChart({
    super.key,
    required this.series,
    required this.selected,
    required this.select,
  });
  final List<UsagePoint> series;
  final int selected;
  final ValueChanged<int> select;

  @override
  State<UsageChart> createState() => _UsageChartState();
}

class _UsageChartState extends State<UsageChart> {
  int? _hover;
  bool _focused = false;

  @override
  void didUpdateWidget(UsageChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.series.length != widget.series.length) _hover = null;
  }

  void _preview(int? index) {
    if (_hover != index) setState(() => _hover = index);
  }

  void _pick(int index) {
    _preview(null);
    widget.select(index);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = Theme.of(context).textTheme;
    final series = widget.series;
    final index = _hover ?? widget.selected;
    final point = series[index];
    final peak = series.fold(0, (n, v) => math.max(n, v.volume.total));
    final maxValue = _scale(peak);
    final label = type.labelSmall?.copyWith(
      fontFeatures: tabular,
      color: scheme.onSurfaceVariant,
    );
    final strings = context.l10n;
    String describe(int day) {
      final value = series[day];
      final date = MaterialLocalizations.of(context)
          .formatMediumDate(value.date);
      return '$date, ${strings.usageDownload} ${usageBytes(value.volume.download)}, '
          '${strings.usageUpload} ${usageBytes(value.volume.upload)}';
    }

    void previous() => _pick(widget.selected - 1);
    void next() => _pick(widget.selected + 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    Text(
                      dayLabel(point.date),
                      style: type.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: tabular,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      usageBytes(point.volume.total),
                      style: type.titleMedium?.copyWith(
                        fontFeatures: tabular,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (peak > 0)
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    '${strings.usagePeak}  ${usageBytes(peak)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: type.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: tabular,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Semantics(
          label: strings.usageTrend,
          value: describe(widget.selected),
          increasedValue: widget.selected < series.length - 1
              ? describe(widget.selected + 1)
              : null,
          decreasedValue: widget.selected > 0
              ? describe(widget.selected - 1)
              : null,
          onIncrease: widget.selected < series.length - 1 ? next : null,
          onDecrease: widget.selected > 0 ? previous : null,
          child: CallbackShortcuts(
            bindings: {
              if (widget.selected > 0)
                const SingleActivator(LogicalKeyboardKey.arrowLeft): previous,
              if (widget.selected < series.length - 1)
                const SingleActivator(LogicalKeyboardKey.arrowRight): next,
            },
            child: Focus(
              onFocusChange: (value) => setState(() => _focused = value),
              child: ExcludeSemantics(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final small = width < 420;
                    final height = small ? 129.0 : 168.0;
                    final inset = peak == 0
                        ? 0.0
                        : small
                        ? 49.0
                        : 61.0;
                    final plot = width - inset;
                    final cell = plot / series.length;
                    final ticks = series.length == 7 && plot >= 335
                        ? 7
                        : plot < 300
                        ? 4
                        : 6;
                    int target(double dx) =>
                        (dx / cell).floor().clamp(0, series.length - 1);
                    return SizedBox(
                      height: height + 38,
                      child: Stack(
                        children: [
                          if (peak > 0)
                            for (final step in [0, 1, 2])
                              Positioned(
                                left: 0,
                                width: inset - 6,
                                top: height * step / 2,
                                height: 16,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    step == 2
                                        ? '0'
                                        : usageBytes(
                                            maxValue ~/ (step + 1),
                                            compact: true,
                                          ),
                                    style: label,
                                  ),
                                ),
                              ),
                          Positioned(
                            left: inset,
                            right: 0,
                            top: 8,
                            height: height,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              onHover: (event) =>
                                  _preview(target(event.localPosition.dx)),
                              onExit: (_) => _preview(null),
                              child: GestureDetector(
                                key: const ValueKey('usage-plot'),
                                behavior: HitTestBehavior.opaque,
                                onTapUp: (details) =>
                                    _pick(target(details.localPosition.dx)),
                                onHorizontalDragUpdate: (details) =>
                                    _pick(target(details.localPosition.dx)),
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _Bars(
                                      series,
                                      maxValue,
                                      widget.selected,
                                      _hover,
                                      scheme,
                                    ),
                                    child: _focused
                                        ? DecoratedBox(
                                            decoration: BoxDecoration(
                                              border: Border.all(
                                                color: scheme.primary,
                                              ),
                                            ),
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          for (var i = 0; i < ticks; i++)
                            _label(
                              i,
                              ticks,
                              series,
                              cell,
                              plot,
                              inset,
                              height,
                              label,
                              scheme,
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _label(
    int i,
    int ticks,
    List<UsagePoint> series,
    double cell,
    double plot,
    double inset,
    double height,
    TextStyle? style,
    ColorScheme scheme,
  ) {
    final day = (i * (series.length - 1) / (ticks - 1)).round();
    const span = 40.0;
    final position = ((day + 0.5) * cell - span / 2).clamp(
      0.0,
      math.max(0.0, plot - span),
    );
    return Positioned(
      left: inset + position,
      width: span,
      top: height + 17,
      height: 20,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          dayLabel(series[day].date),
          style: day == widget.selected
              ? style?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.bold,
                )
              : style,
        ),
      ),
    );
  }
}

// Round to a useful axis ceiling in binary units, with a readable midpoint.
int _scale(int peak) {
  if (peak <= 2) return 2;
  var unit = 1;
  while (peak >= unit * 1024) {
    unit *= 1024;
  }
  final step = peak > unit * 100
      ? 20 * unit
      : peak > unit * 10
      ? 2 * unit
      : math.max(1, unit ~/ 2);
  return (peak / step).ceil() * step;
}

class _Bars extends CustomPainter {
  const _Bars(
    this.series,
    this.ceiling,
    this.selected,
    this.hover,
    this.scheme,
  );
  final List<UsagePoint> series;
  final int ceiling;
  final int selected;
  final int? hover;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final height = size.height;
    final step = size.width / series.length;
    final width = math.min(step * .64, 36.0);
    final ink = Paint()..color = scheme.outlineVariant.withValues(alpha: .55);
    for (final y in [0.0, height / 2, height]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), ink);
    }
    final upload = uploadColor(scheme);
    for (var i = 0; i < series.length; i++) {
      final value = series[i].volume;
      final center = (i + .5) * step;
      final x = center - width / 2;
      final active = i == selected || i == hover;
      if (active) {
        final stripe = math.min(step, width + 16);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(center - stripe / 2, -5, stripe, height + 10),
            const Radius.circular(8),
          ),
          ink
            ..color = scheme.primary.withValues(
              alpha: i == selected ? .11 : .06,
            ),
        );
      }
      final bar = math.max(2.0, value.total / ceiling * height);
      final top = height - bar;
      final radius = Radius.circular(math.min(5, width / 2));
      final shape = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, top, width, bar),
        topLeft: radius,
        topRight: radius,
      );
      if (value.total == 0) {
        canvas.drawRRect(
          shape,
          ink..color = active ? scheme.primary : scheme.outlineVariant,
        );
      } else {
        final split = height - bar * value.download / value.total;
        final opacity = active ? 1.0 : .72;
        canvas.save();
        canvas.clipRRect(shape);
        canvas.drawRect(
          Rect.fromLTRB(x, top, x + width, split),
          ink..color = upload.withValues(alpha: opacity),
        );
        canvas.drawRect(
          Rect.fromLTRB(x, split, x + width, height),
          ink..color = scheme.primary.withValues(alpha: opacity),
        );
        canvas.restore();
      }
      if (i == selected) {
        final marker = math.min(width + 3, 20.0);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(center - marker / 2, height + 3, marker, 3),
            const Radius.circular(2),
          ),
          ink..color = scheme.primary,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Bars old) =>
      series != old.series ||
      ceiling != old.ceiling ||
      selected != old.selected ||
      hover != old.hover ||
      scheme != old.scheme;
}
