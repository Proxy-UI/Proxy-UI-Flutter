part of 'access_panel.dart';

class _AccessEditor extends StatefulWidget {
  const _AccessEditor({
    required this.state,
    required this.view,
    required this.graph,
    required this.endpoint,
    required this.settings,
    required this.title,
    required this.replace,
  });
  final ProxyState state;
  final AccessSnapshot view;
  final RouteGraph? graph;
  final UpstreamEndpoint? endpoint;
  final AccessMap? settings;
  final String title;
  final bool replace;

  @override
  State<_AccessEditor> createState() => _AccessEditorState();
}

class _AccessEditorState extends State<_AccessEditor> {
  bool get _graph => widget.graph != null;
  late final List<NodeTarget> _options;
  late final Set<RouteKey> _enabled;
  late final Set<RouteKey> _baseline;
  late final List<bool> _join;
  late final TextEditingController _budget;
  late String _mode;
  late String _wire;
  late bool _allow, _dedicated;
  bool _saving = false;
  final _reset = <String>{};
  Set<String> get _locked => {
    for (final p in _pins) p.nodeId,
    if (!_graph)
      if (widget.view.settings(null)?['node_id'] case final String previous)
        previous,
  }.intersection(widget.view.locked);
  AccessFailure? _error;
  bool get _secure => widget.state.config.secureTransport;
  List<NodeTarget> get _pins =>
      _options.where((p) => _enabled.contains(p.key)).toList();

  @override
  void initState() {
    super.initState();
    final prior = widget.settings;
    final graph = widget.graph;
    final saved = widget.view.selection(graph?.id);
    final rebound = graph != null && saved != null && !saved.matches(graph);
    _mode = prior == null
        ? 'auto'
        : _graph
        ? prior['quality_failover'] == true
              ? 'auto'
              : 'fixed'
        : prior['mode'] as String;
    _wire =
        prior?['wire'] as String? ??
        (_graph && prior != null ? 'default' : 'auto');
    _allow = prior?['allow_advertised_ports'] == true;
    _dedicated = prior?['dedicated_key'] == true;
    _budget = TextEditingController(
      text: (prior?['setup_budget_ms'] ?? 4000).toString(),
    );
    final List<NodeTarget> savedPins;
    if (graph != null) {
      savedPins = graph.chain;
      _options = List.of(graph.chain);
      _enabled = {for (final pin in _options) pin.key};
    } else {
      final anchor = widget.endpoint!;
      // Host-only dashboard matches must never authorize a second instance.
      final matches = widget.state.nodes
          .where(
            (node) => widget.state
                .endpointsOf(node)
                .any((e) => sameSocket(e, anchor)),
          )
          .toList();
      final selectedId = prior?['node_id'] ?? widget.state.currentNodeId;
      final exact =
          matches.where((n) => n.nodeId == selectedId).firstOrNull ??
          (matches.length == 1 ? matches.single : null);
      final id =
          prior?['node_id'] as String? ??
          exact?.nodeId ??
          'manual-${anchor.address}';
      savedPins = [
        for (final e in prior?['endpoints'] as List? ?? const [])
          NodeTarget.fromPin({...e as Map, 'node_id': id}),
      ];
      // Saved endpoints may differ in DNS case or a final dot. Keep every
      // approved spelling and its original baseline index on a no-op save.
      _options = savedPins.isEmpty
          ? [NodeTarget(id, anchor)]
          : List.of(savedPins);
      final sockets = {for (final pin in _options) socketKey(pin.endpoint)};
      void add(UpstreamEndpoint e) {
        if (e.host == anchor.host &&
            _options.length < 8 &&
            sockets.add(socketKey(e))) {
          _options.add(NodeTarget(id, e));
        }
      }

      _enabled = {for (final p in _options) p.key};
      if (exact != null && exact.nodeId == id) {
        for (final endpoint in widget.state.endpointsOf(exact)) {
          add(endpoint);
        }
      }
      if (!widget.replace && saved != null) {
        for (final c in saved.candidates) {
          if (c.pin.nodeId == id && c.verified) {
            add(c.pin.endpoint);
          }
        }
      }
    }
    _join = List.filled(_options.length, false);
    if (!rebound) {
      for (final tier in prior?['tiers'] as List? ?? const []) {
        for (final i in (tier as List).cast<int>().skip(1)) {
          if (i > 0 && i < _join.length) _join[i] = true;
        }
      }
    }
    _baseline = {
      if (!rebound && !_secure)
        for (final i
            in (prior?['legacy_baseline'] as List? ?? const []).cast<int>())
          if (i >= 0 && i < savedPins.length) savedPins[i].key,
    };
  }

  @override
  void dispose() {
    _budget.dispose();
    super.dispose();
  }

  AccessMap? _settings() {
    if (_mode == 'off') return null;
    final pins = _pins;
    final baseline = [
      if (_wire == 'auto' && !_secure)
        for (final (i, pin) in pins.indexed)
          if (_baseline.contains(pin.key)) i,
    ];
    final tiers = <List<int>>[];
    if (_graph && _mode == 'auto' && _join.contains(true)) {
      for (var i = 0; i < pins.length; i++) {
        if (i == 0 || !_join[i]) tiers.add([]);
        tiers.last.add(i);
      }
    }
    return {
      ...?widget.settings,
      if (_graph) ...{
        'id': widget.graph!.id,
        'quality_failover': _mode == 'auto',
        'tiers': tiers,
      } else ...{
        'node_id': pins.first.nodeId,
        'endpoints': [for (final pin in pins) pin.toPin()..remove('node_id')],
        'mode': _mode,
        'allow_advertised_ports': _mode == 'auto' && _allow,
        'dedicated_key': _mode == 'auto' && _allow && _dedicated,
        'setup_budget_ms': int.tryParse(_budget.text.trim()),
      },
      'wire': _wire == 'default' ? null : _wire,
      'min_wire': _wire == 'default'
          ? null
          : (_wire == 'legacy' || baseline.isNotEmpty ? 'legacy' : 'v3'),
      'legacy_baseline': baseline,
    };
  }

  Future<void> _save() async {
    if (_saving) return;
    final s = context.l10n;
    final value = _settings();
    if (value != null && !_graph) {
      final budget = value['setup_budget_ms'];
      if (budget is! int || budget < 100 || budget > 10000) {
        setState(() => _error = AccessFailure.invalid);
        return;
      }
    }
    final nodes = _reset.intersection(_locked);
    if (nodes.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.accessReset),
          content: SingleChildScrollView(
            child: Text('${s.accessResetHint}\n\n${nodes.join('\n')}'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.accessReset),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final view = widget.view;
    final policy = view.edit(graphId: widget.graph?.id, settings: value);
    final store = widget.state.access;
    final edit = view.update(
      policy,
      reviewed: widget.graph,
      reset: nodes.toList(),
    );
    final error = await store.apply(edit);
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
    } else {
      if (error == AccessFailure.conflict) await store.read();
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final active = _mode != 'off';
    final saved = widget.view.selection(widget.graph?.id);
    final fixed = !_graph && _mode == 'fixed';
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 490,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_graph && saved != null && !saved.matches(widget.graph!))
              Text(s.accessUnbound),
            if (widget.replace) Text(s.accessReplace),
            DropdownButtonFormField<String>(
              initialValue: _mode,
              isExpanded: true,
              decoration: InputDecoration(labelText: s.accessTitle),
              items: [
                if (widget.settings != null)
                  DropdownMenuItem(value: 'off', child: Text(s.accessExisting)),
                DropdownMenuItem(
                  value: 'fixed',
                  child: Text(_graph ? s.accessObserve : s.accessFixed),
                ),
                DropdownMenuItem(
                  value: 'auto',
                  child: Text(_graph ? s.accessQualityRouting : s.accessAuto),
                ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _mode = value!;
                      if (_graph && _mode == 'fixed') {
                        _wire =
                            widget.settings?['wire'] as String? ?? 'default';
                      } else if (_mode == 'auto') {
                        _wire = 'auto';
                      } else if (!_graph && _mode == 'fixed') {
                        _enabled
                          ..clear()
                          ..add(_options.first.key);
                        if (_wire == 'auto') _wire = _secure ? 'v3' : 'legacy';
                      }
                    }),
            ),
            if (active) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: ValueKey(_mode),
                initialValue: _wire,
                isExpanded: true,
                decoration: InputDecoration(labelText: s.accessWire),
                items: [
                  if (!fixed)
                    DropdownMenuItem(
                      value: 'auto',
                      child: Text(s.accessAutoWire),
                    ),
                  if (_graph)
                    DropdownMenuItem(
                      value: 'default',
                      child: Text(s.accessExisting),
                    ),
                  const DropdownMenuItem(value: 'v3', child: Text('v3')),
                  if (!_secure || _wire == 'legacy')
                    const DropdownMenuItem(
                      value: 'legacy',
                      child: Text('legacy'),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _wire = value!),
              ),
              if (widget.state.websiteRules.policy.mode == ProbeMode.carrier)
                Text(s.accessCarrierOnly),
              const SizedBox(height: 18),
              Text(
                s.accessAllowed,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (_graph && _mode == 'auto') Text(s.accessTiers),
              for (final (i, pin) in _options.indexed)
                if (i == 0 || !fixed) ...[
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      '${pin.endpoint.transport.label} · ${pin.endpoint.address}',
                    ),
                    subtitle: Text(pin.nodeId),
                    value: _enabled.contains(pin.key),
                    onChanged: _graph || i == 0 || _saving
                        ? null
                        : (value) => setState(() {
                            if (value == true) {
                              _enabled.add(pin.key);
                            } else {
                              _enabled.remove(pin.key);
                              _baseline.remove(pin.key);
                            }
                          }),
                  ),
                  if (_graph && _mode == 'auto' && i > 0)
                    CheckboxListTile(
                      contentPadding: const EdgeInsetsDirectional.only(
                        start: 16,
                      ),
                      dense: true,
                      title: Text(s.accessSameTier),
                      value: _join[i],
                      onChanged: _saving
                          ? null
                          : (v) => setState(() => _join[i] = v!),
                    ),
                ],
              if (_wire == 'auto') ...[
                if (!_secure) ...[
                  const Divider(),
                  Text(
                    s.accessBaseline,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(s.accessBaselineHint),
                  for (final pin in _pins)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        '${pin.endpoint.transport.label} · ${pin.endpoint.address}',
                      ),
                      value: _baseline.contains(pin.key),
                      onChanged: _saving
                          ? null
                          : (v) => setState(() {
                              if (v == true) {
                                _baseline.add(pin.key);
                              } else {
                                _baseline.remove(pin.key);
                              }
                            }),
                    ),
                ],
                if (_secure || _baseline.isEmpty) Text(s.accessRequire),
              ],
              if (!_graph) ...[
                if (!fixed) ...[
                  const Divider(),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.accessAdvertise),
                    subtitle: Text(s.accessTrustHint),
                    value: _allow,
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _allow = v),
                  ),
                  if (_allow)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(s.accessDedicated),
                      value: _dedicated,
                      onChanged: _saving
                          ? null
                          : (v) => setState(() => _dedicated = v!),
                    ),
                ],
                TextField(
                  controller: _budget,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: s.accessBudget,
                    helperText: '100 – 10000',
                  ),
                ),
              ],
            ],
            if (!_secure && _locked.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                initiallyExpanded: _error == AccessFailure.minimum,
                title: Text(s.accessReset),
                children: [
                  Text(s.accessResetHint),
                  for (final node in _locked)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(node),
                      value: _reset.contains(node),
                      onChanged: _saving
                          ? null
                          : (value) => setState(() {
                              if (value == true) {
                                _reset.add(node);
                              } else {
                                _reset.remove(node);
                              }
                            }),
                    ),
                ],
              ),
            if (_error case final error?)
              Text(
                _message(s, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: _saving ? null : _save, child: Text(s.save)),
      ],
    );
  }
}

class _TestSourceEditor extends StatefulWidget {
  const _TestSourceEditor({required this.store, required this.view});
  final AdaptiveAccess store;
  final AccessSnapshot view;
  @override
  State<_TestSourceEditor> createState() => _TestSourceEditorState();
}

class _TestSourceEditorState extends State<_TestSourceEditor> {
  late final _prior = widget.view.policy['test_source'] as Map?;
  late final _url = TextEditingController(text: _prior?['url'] as String?);
  late final _digest = TextEditingController(
    text: _prior?['sha256'] as String?,
  );
  AccessFailure? _error;
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    _digest.dispose();
    super.dispose();
  }

  Future<void> _save(bool clear) async {
    setState(() => _busy = true);
    final policy = {
      ...widget.view.policy,
      'test_source': clear
          ? null
          : {'url': _url.text.trim(), 'sha256': _digest.text.trim()},
    };
    final error = await widget.store.apply(widget.view.update(policy));
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    return AlertDialog(
      title: Text(s.accessTest),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s.accessSampleHint),
            TextField(
              controller: _url,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'HTTPS URL'),
            ),
            TextField(
              controller: _digest,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'SHA-256'),
            ),
            if (_error case final error?)
              Text(
                _message(s, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        if (_prior != null)
          TextButton(
            onPressed: _busy ? null : () => _save(true),
            child: Text(s.accessPassive),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _save(false),
          child: Text(s.save),
        ),
      ],
    );
  }
}
