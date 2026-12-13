import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/country_atlas.dart';
import '../../models/node_model.dart';
import '../../models/traffic_usage.dart';
import '../../providers/proxy_provider.dart';
import 'node_breakdown.dart';
import 'overview.dart';

class UsagePage extends StatelessWidget {
  const UsagePage({super.key});

  @override
  Widget build(BuildContext context) {
    final (running, localOnly, nodes) = context
        .select<ProxyState, (bool, bool, List<NodeInfo>)>(
          (state) => (state.isRunning, state.isLocalOnly, state.nodes),
        );
    return _HistoryView(running: running, localOnly: localOnly, nodes: nodes);
  }
}

class _HistoryView extends StatefulWidget {
  const _HistoryView({
    required this.running,
    required this.localOnly,
    required this.nodes,
  });
  final bool running;
  final bool localOnly;
  final List<NodeInfo> nodes;

  @override
  State<_HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<_HistoryView>
    with WidgetsBindingObserver {
  TrafficUsage? _history;
  UsageReport? _report;
  Timer? _timer;
  bool _visible = true;
  bool _error = false;
  bool _loading = false;
  bool _fullReadPending = false;
  bool _byDay = true;
  int _period = TrafficUsage.retention;
  DateTime? _picked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _visible = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didUpdateWidget(_HistoryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nodes != widget.nodes) _report = null;
    if (oldWidget.running != widget.running ||
        oldWidget.localOnly != widget.localOnly) {
      _refresh(full: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_visible) _refresh(full: true);
  }

  Future<void> _refresh({bool full = false}) async {
    if (!_visible || !mounted) return;
    if (_loading) {
      // A stop/foreground transition during an in-flight poll must not leave
      // the last few bytes hidden until tomorrow.
      _fullReadPending |= full;
      return;
    }
    _fullReadPending = false;
    _timer?.cancel();
    _loading = true;
    final previous = full ? null : _history;
    try {
      final raw = await context.read<ProxyState>().trafficUsage(
        knownToday: previous == null ? null : usageDate(previous.today),
      );
      if (!mounted) return;
      final history = TrafficUsage.read(raw, previous: previous);
      if (history != _history || _error) {
        setState(() {
          _history = history;
          _error = false;
          _report = null;
          final age = _picked == null
              ? 0
              : history.today.difference(_picked!).inDays;
          if (age >= _period || age < 0) _picked = null;
        });
      }
    } catch (_) {
      if (mounted && !_error) setState(() => _error = true);
    } finally {
      _loading = false;
      if (mounted && _visible) {
        final now = DateTime.now();
        final midnight = DateTime(
          now.year,
          now.month,
          now.day + 1,
        ).difference(now);
        const poll = Duration(seconds: 10);
        final updating = widget.running && !widget.localOnly;
        _timer = _fullReadPending
            ? Timer(Duration.zero, () => _refresh(full: true))
            : Timer(updating && poll < midnight ? poll : midnight, _refresh);
      }
    }
  }

  UsageReport _summarize(TrafficUsage history) {
    final state = context.read<ProxyState>();
    final index = <UsageEndpoint, List<NodeInfo>>{};
    for (final node in widget.nodes) {
      for (final ep in state.endpointsOf(node)) {
        final key = (
          host: ep.host.toLowerCase(),
          port: ep.port,
          carrier: ep.transport,
        );
        (index[key] ??= []).add(node);
      }
    }
    return UsageReport(history, _period, (pin) {
      final endpoint = pin.endpoint;
      if (endpoint == null) return (id: '', address: '', country: '');
      final candidates = index[endpoint];
      final match = pin.id == null
          ? candidates?.singleOrNull
          : candidates?.where((node) => node.nodeId == pin.id).singleOrNull;
      if (match == null) {
        return (id: pin.id ?? '', address: endpoint.address.label, country: '');
      }
      return (
        id: match.nodeId,
        address: match.endpoint!.address,
        country: normalizeCountryCode(state.effectiveCountry(match)),
      );
    });
  }

  void _range(int days) {
    setState(() {
      _period = days;
      _report = null;
      if (_picked != null &&
          _history!.today.difference(_picked!).inDays >= days) {
        _picked = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final history = _history;
    final s = context.l10n;
    if (history == null) {
      if (!_error) return const Center(child: CircularProgressIndicator());
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.insert_chart_outlined_rounded, size: 36),
            const SizedBox(height: 12),
            Text(s.usageLoadError),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => _refresh(full: true),
              icon: const Icon(Icons.refresh),
              label: Text(s.retry),
            ),
          ],
        ),
      );
    }
    final report = _report ??= _summarize(history);
    final selected = (_picked ?? history.today)
        .difference(report.series.first.date)
        .inDays
        .clamp(0, report.series.length - 1);
    void select(int index) {
      if (_byDay && index == selected) return;
      final date = report.series[index].date;
      setState(() {
        _byDay = true;
        _picked = date == history.today ? null : date;
      });
    }

    final theme = Theme.of(context);
    final note = _error
        ? s.usageLoadError
        : history.saveFailed
        ? s.usageSaveError
        : widget.localOnly
        ? s.usageLocalOnly
        : null;
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 600;
          final gutter = compact ? 14.0 : 26.0;
          final margin = box.maxWidth > 1232
              ? gutter + (box.maxWidth - 1232) / 2
              : gutter;
          final header = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _toolbar(context, compact),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    note,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: _error || history.saveFailed
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              SizedBox(height: compact ? 12 : 18),
              UsageOverview(
                empty: history.days.isEmpty,
                series: report.series,
                total: report.total,
                selected: selected,
                select: select,
              ),
            ],
          );
          return RefreshIndicator(
            onRefresh: () => _refresh(full: true),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    margin,
                    compact ? 12 : 22,
                    margin,
                    0,
                  ),
                  sliver: SliverToBoxAdapter(child: header),
                ),
                if (history.days.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(margin, 0, margin, 30),
                    sliver: NodeBreakdown(
                      report: report,
                      selected: selected,
                      byDay: _byDay,
                      select: select,
                      setByDay: (value) => setState(() => _byDay = value),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _toolbar(BuildContext context, bool compact) {
    final theme = Theme.of(context);
    final titleStyle = compact
        ? theme.textTheme.titleLarge
        : theme.textTheme.headlineSmall;
    final s = context.l10n;
    final info = IconButton(
      icon: const Icon(Icons.info_outline_rounded, size: 19),
      color: theme.colorScheme.onSurfaceVariant,
      tooltip: s.usageInfo,
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.usageInfo),
          content: Text(s.usageNotice),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(s.usageClose),
            ),
          ],
        ),
      ),
    );
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 4,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                s.usageTitle,
                style: titleStyle?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            info,
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 7, label: Text(s.usageSeven)),
                  ButtonSegment(
                    value: TrafficUsage.retention,
                    label: Text(s.usageThirty),
                  ),
                ],
                selected: {_period},
                onSelectionChanged: (values) => _range(values.single),
              ),
            ),
            if (!compact) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: s.usageRefresh,
                onPressed: () => _refresh(full: true),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
