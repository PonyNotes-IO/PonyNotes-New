import 'dart:async';

import 'package:flutter/material.dart';

import '../application/agent_reference.dart';
import '../application/agent_starter_question.dart';
import 'agent_welcome.dart';

class AgentStarterWelcome extends StatefulWidget {
  const AgentStarterWelcome({
    super.key,
    required this.pageHeight,
    required this.enabled,
    required this.scope,
    required this.references,
    required this.load,
    required this.onPrompt,
    this.footer,
  });

  final double pageHeight;
  final bool enabled;
  final Object scope;
  final List<AgentReference> references;
  final Future<AgentStarterSet?> Function()? load;
  final ValueChanged<AgentStarterQuestion> onPrompt;
  final Widget? footer;

  @override
  State<AgentStarterWelcome> createState() => _AgentStarterWelcomeState();
}

class _AgentStarterWelcomeState extends State<AgentStarterWelcome> {
  AgentStarterSet? _result;
  bool _loading = false;
  bool _failed = false;
  Timer? _debounce;
  int _generation = 0;
  late Object _requestScope;

  Object get _scope => (
        widget.scope,
        widget.load != null,
        widget.references.map((item) => item.key).join(','),
      );

  @override
  void initState() {
    super.initState();
    _requestScope = _scope;
    _loading = widget.load != null;
    if (_loading) unawaited(_fetch());
  }

  @override
  void didUpdateWidget(covariant AgentStarterWelcome oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _scope;
    if (next == _requestScope) return;
    _requestScope = next;
    _generation++;
    _debounce?.cancel();
    _result = null;
    _failed = false;
    _loading = widget.load != null;
    if (_loading) {
      _debounce = Timer(const Duration(milliseconds: 300), _fetch);
    }
  }

  Future<void> _fetch() async {
    final generation = ++_generation;
    try {
      final result = await widget.load!();
      if (!mounted || generation != _generation) return;
      setState(() {
        _result = result;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _result = null;
        _loading = false;
        _failed = true;
      });
    }
  }

  void _refresh() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    unawaited(_fetch());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AgentWelcome(
        pageHeight: widget.pageHeight,
        prompts: _result?.items ?? const [],
        onPrompt: widget.enabled && !_loading ? widget.onPrompt : null,
        onRefresh:
            widget.enabled && !_loading && (_result?.enabled == true || _failed)
                ? _refresh
                : null,
        loading: _loading,
        failed: _failed,
        empty: _result?.enabled == true && _result!.items.isEmpty,
        footer: widget.footer,
      );
}
