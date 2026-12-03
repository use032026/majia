import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/agent_service.dart';
import '../core/app_scope.dart';
import '../core/h5_attribution.dart';
import '../widgets/s86_widgets.dart';

class InviteCodeField extends StatefulWidget {
  const InviteCodeField({
    super.key,
    required this.controller,
    this.decoration = const InputDecoration(),
    this.enabled = true,
    this.binding = false,
  });

  final TextEditingController controller;
  final InputDecoration decoration;
  final bool enabled;
  final bool binding;

  @override
  State<InviteCodeField> createState() => _InviteCodeFieldState();
}

class _InviteCodeFieldState extends State<InviteCodeField> {
  final _focus = FocusNode();
  String _checked = '';
  String _name = '';
  String? _status;
  int _revision = 0;
  AgentService? _agent;
  AgentOwner? _owner;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    widget.controller.addListener(_onInput);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final agent = AppScope.of(context).agent;
    final owner = agent.owner;
    if (identical(_agent, agent) && _owner == owner) return;
    _agent = agent;
    _owner = owner;
    _reset();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_check());
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onInput);
    _focus.dispose();
    super.dispose();
  }

  void _reset() {
    _revision++;
    _checked = '';
    _name = '';
    _status = null;
  }

  void _onInput() {
    if (normalizeInviteCode(widget.controller.text) != _checked &&
        _checked.isNotEmpty) {
      setState(_reset);
    }
  }

  void _onFocus() {
    if (!_focus.hasFocus) unawaited(_check());
  }

  Future<void> _check() async {
    final agent = _agent;
    final owner = _owner;
    final code = normalizeInviteCode(widget.controller.text);
    if (agent == null ||
        code.isEmpty ||
        agent.owner != owner ||
        code == _checked && _status != null) {
      return;
    }
    final revision = ++_revision;
    setState(() {
      _checked = code;
      _name = '';
      _status = 'checking';
    });
    try {
      final result = await agent.checkCode(code);
      if (!mounted || _revision != revision || agent.owner != owner) return;
      setState(() {
        _status = result.valid ? 'valid' : 'invalid';
        _name = result.name;
      });
    } catch (_) {
      if (!mounted || _revision != revision || agent.owner != owner) return;
      setState(() => _status = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    final status = _status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const ValueKey('agent-invite-code'),
          controller: widget.controller,
          focusNode: _focus,
          enabled: widget.enabled,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          textCapitalization: widget.binding
              ? TextCapitalization.characters
              : TextCapitalization.none,
          inputFormatters: [
            FilteringTextInputFormatter.deny(RegExp(r'\s+')),
            LengthLimitingTextInputFormatter(32),
          ],
          decoration: widget.decoration.copyWith(
            hintText: t(
              widget.binding
                  ? 'agentRebate.bindPlaceholder'
                  : 'agentRebate.registerInvitePlaceholder',
            ),
          ),
          onSubmitted: (_) => unawaited(_check()),
        ),
        if (status != null)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              switch (status) {
                'valid' => t(
                  widget.binding
                      ? 'agentRebate.bindInviter'
                      : 'agentRebate.registerInviter',
                  args: {'name': _name.isEmpty ? '--' : _name},
                ),
                'invalid' => t(
                  widget.binding
                      ? 'agentRebate.bindInvalid'
                      : 'agentRebate.registerInviteInvalid',
                ),
                _ => t('agentRebate.registerInviteChecking'),
              },
              style: TextStyle(
                color: switch (status) {
                  'valid' => configuredColor(context, 'var(--color-success)'),
                  'invalid' => configuredColor(context, 'var(--color-warning)'),
                  _ => configuredColor(context, 'var(--color-text-3)'),
                },
                fontSize: 12,
              ),
            ),
          ),
      ],
    );
  }
}
