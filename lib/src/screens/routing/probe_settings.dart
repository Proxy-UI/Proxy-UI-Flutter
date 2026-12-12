import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/route_graph.dart';
import '../../services/website_rules.dart';
import 'common.dart';

class ProbeSettings extends StatefulWidget {
  const ProbeSettings({super.key, required this.store});
  final WebsiteRules store;
  @override
  State<ProbeSettings> createState() => _ProbeSettingsState();
}

class _ProbeSettingsState extends State<ProbeSettings> {
  late final _initial = widget.store.policy;
  late int _interval = _initial.interval;
  late int _recheck = _initial.recheck;
  late int _jitter = _initial.jitter;
  late int _concurrency = _initial.concurrency;
  late int _grace = _initial.grace;
  late ProbeMode _mode = _initial.mode;
  WebsiteRuleError? _error;
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    final result = await widget.store.setScheduler(
      ProbePolicy(
        mode: _mode,
        enabled: widget.store.policy.enabled,
        interval: _interval,
        recheck: _recheck,
        jitter: _jitter,
        concurrency: _concurrency,
        grace: _grace,
      ),
    );
    if (!mounted) return;
    if (result == null) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _busy = false;
      _error = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 530;
    Widget field(
      String title,
      int value,
      List<int> options,
      ValueChanged<int> change, {
      bool duration = true,
    }) {
      final all = ({...options, value}.toList()..sort());
      return DropdownButtonFormField<int>(
        key: ValueKey((title, value)),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: title,
          border: const OutlineInputBorder(),
        ),
        items: [
          for (final v in all)
            DropdownMenuItem(
              value: v,
              child: Text(duration ? secondsLabel(s, v) : v.toString()),
            ),
        ],
        onChanged: _busy
            ? null
            : (v) {
                if (v != null) setState(() => change(v));
              },
      );
    }

    Widget pair(Widget a, Widget b) => narrow
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [a, const SizedBox(height: 18), b],
          )
        : Row(
            children: [
              Expanded(child: a),
              const SizedBox(width: 14),
              Expanded(child: b),
            ],
          );
    return AlertDialog(
      title: Text(s.routeSettings),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      content: SizedBox(
        width: 490,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            pair(
              field(
                s.routeInterval,
                _interval,
                [5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600],
                (v) {
                  _interval = v;
                  if (_recheck > v) _recheck = v;
                },
              ),
              field(
                s.routeRecheck,
                _recheck,
                [
                  1,
                  3,
                  5,
                  10,
                  15,
                  30,
                  60,
                  120,
                ].where((v) => v <= _interval).toList(),
                (v) => _recheck = v,
              ),
            ),
            const SizedBox(height: 18),
            pair(
              field(s.routeJitter, _jitter, [
                0,
                1,
                2,
                3,
                5,
                10,
                30,
              ], (v) => _jitter = v),
              field(
                s.routeConcurrency,
                _concurrency,
                [1, 2, 4, 8, 16],
                (v) => _concurrency = v,
                duration: false,
              ),
            ),
            const SizedBox(height: 18),
            field(s.routeGrace, _grace, [
              60,
              300,
              600,
              1800,
              3600,
            ], (v) => _grace = v),
            const SizedBox(height: 18),
            DropdownButtonFormField<ProbeMode>(
              initialValue: _mode,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: s.routeProbeMode,
                border: const OutlineInputBorder(),
              ),
              items: [
                DropdownMenuItem(
                  value: ProbeMode.native,
                  child: Text(s.routeNative),
                ),
                DropdownMenuItem(
                  value: ProbeMode.carrier,
                  child: Text(s.routeCarrier),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _mode = v ?? _mode),
            ),
            const SizedBox(height: 10),
            Text(
              s.routeModeHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (_error != null)
              Text(
                routeError(s, _error!),
                style: TextStyle(color: theme.colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: _busy ? null : _save, child: Text(s.save)),
      ],
    );
  }
}
