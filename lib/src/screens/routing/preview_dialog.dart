import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../models/route_graph.dart';
import '../../models/website_rule.dart';
import '../../providers/proxy_provider.dart';
import '../../services/website_rules.dart';
import 'common.dart';

class PreviewDialog extends StatefulWidget {
  const PreviewDialog({super.key, required this.state});
  final ProxyState state;
  @override
  State<PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<PreviewDialog> {
  final _input = TextEditingController();
  RoutePreview? _result;
  WebsiteRuleError? _error;
  bool _loading = false;
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    if (_loading || _input.text.trim().isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final preview = await widget.state.websiteRules.resolve(
        _input.text.trim(),
      );
      if (mounted) setState(() => _result = preview);
    } on WebsiteRuleError catch (error) {
      if (mounted) setState(() => _error = error);
    } catch (_) {
      if (mounted) setState(() => _error = WebsiteRuleError.storage);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.l10n;
    final result = _result;
    return AlertDialog(
      title: Text(s.routeTest),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      content: SizedBox(
        width: 450,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s.routeTestHint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 16),
            TextField(
              controller: _input,
              autofocus: true,
              enabled: !_loading,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: s.websiteSite,
                hintText: 'https://api.example.org',
                prefixIcon: const Icon(Icons.language),
                errorText: _error == null ? null : routeError(s, _error!),
                errorMaxLines: 4,
              ),
              onChanged: (_) => setState(() {
                _result = null;
                _error = null;
              }),
              onSubmitted: (_) => _run(),
            ),
            if (result != null) ...[
              const SizedBox(height: 18),
              _PreviewResult(value: result, state: widget.state),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.close),
        ),
        FilledButton(
          onPressed: _loading || _input.text.trim().isEmpty ? null : _run,
          child: Text(s.routeCheck),
        ),
      ],
    );
  }
}

class _PreviewResult extends StatelessWidget {
  const _PreviewResult({required this.value, required this.state});
  final RoutePreview value;
  final ProxyState state;
  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final theme = Theme.of(context);
    final title = switch (value.target) {
      GraphTarget(:final id) => state.websiteRules.graph(id)?.name ?? id,
      DirectTarget() => s.websiteDirect,
      NodeTarget() => s.websiteNode,
      null when value.useUpstream => s.routeSingleMode,
      null => value.protected ? s.routeProtected : s.routeNormal,
    };
    final host = value.host.contains(':') ? '[${value.host}]' : value.host;
    return RouteSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$host:${value.port}', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          if (value.rule != null)
            Text(s.routeMatch(value.rule!), style: theme.textTheme.bodySmall)
          else if (value.target is GraphTarget)
            Text(s.routeDefault, style: theme.textTheme.bodySmall),
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          for (final node in value.skipped) ...[
            const SizedBox(height: 12),
            HopLabel(
              node,
              state,
              subtitle: '${s.routeSkipped} · ${node.endpoint.label}',
            ),
          ],
          if (value.chosen case final node?) ...[
            const SizedBox(height: 12),
            HopLabel(
              node,
              state,
              subtitle:
                  '${s.routeNext} · ${node.endpoint.address} · ${node.endpoint.transport.label}',
            ),
          ],
          if (value.exhausted)
            Text(
              s.routeExhausted,
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
      ),
    );
  }
}
