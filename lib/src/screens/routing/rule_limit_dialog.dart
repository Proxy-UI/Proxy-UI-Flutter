import 'package:flutter/material.dart';
import 'package:proxy_ui/l10n/app_language.dart';

import '../../services/website_rules.dart';
import 'common.dart';

class RuleLimitDialog extends StatefulWidget {
  const RuleLimitDialog({super.key, required this.store, required this.limit});

  final WebsiteRules store;
  final int limit;

  @override
  State<RuleLimitDialog> createState() => _RuleLimitDialogState();
}

class _RuleLimitDialogState extends State<RuleLimitDialog> {
  late final _input = TextEditingController(text: widget.limit.toString());
  bool _saving = false;
  WebsiteRuleError? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final limit = int.tryParse(_input.text.trim(), radix: 10);
    if (limit == null || limit < 1 || limit > 0xffffffff) {
      setState(() => _error = WebsiteRuleError.invalidRuleLimit);
      return;
    }
    // The store checks the current count under its writer lock.
    setState(() {
      _saving = true;
      _error = null;
    });
    final error = await widget.store.setRuleLimit(limit);
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _saving = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    return AlertDialog(
      title: Text(strings.websiteRuleLimit),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _input,
          autofocus: true,
          enabled: !_saving,
          keyboardType: TextInputType.number,
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: strings.websiteRuleLimit,
            errorText: _error == null ? null : routeError(strings, _error!),
            errorMaxLines: 3,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(strings.save),
        ),
      ],
    );
  }
}
