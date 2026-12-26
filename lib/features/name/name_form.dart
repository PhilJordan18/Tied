import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart';
import '../../components/state_views.dart';
import '../../data/profile_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../session/name_gate.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';

/// The field for the display name and the button that saves it (#15), the
/// same for the first name and for a change.
class NameForm extends ConsumerStatefulWidget {
  const NameForm({
    super.key,
    required this.action,
    required this.autofocus,
    this.onTyped,
    this.onRefused,
    this.onBusy,
    required this.onSaved,
  });

  /// What the button says at rest.
  final String action;
  final bool autofocus;
  final ValueChanged<String>? onTyped;
  final VoidCallback? onRefused;

  /// Whether the name is on its way.
  final ValueChanged<bool>? onBusy;

  /// Runs once the server has the name, before the router knows.
  final Future<void> Function() onSaved;

  @override
  ConsumerState<NameForm> createState() => _NameFormState();
}

enum _Problem { empty, tooLong }

class _NameFormState extends ConsumerState<NameForm> {
  late final NameGate _gate = ref.read(nameGateProvider);
  final _text = TextEditingController();
  final _focus = FocusNode();
  _Problem? _problem;
  Object? _failure;
  bool _busy = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _text.text = _gate.name ?? '';
    _gate.addListener(_onName);
  }

  @override
  void dispose() {
    _gate.removeListener(_onName);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The name of today may arrive after the page; it never replaces what is
  /// being typed.
  void _onName() {
    if (_text.text.isEmpty) _text.text = _gate.name ?? '';
  }

  void _onTyped(String text) {
    widget.onTyped?.call(text);
    if (_problem != null) setState(() => _problem = null);
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = cleanDisplayName(_text.text);
    final problem = name == null
        ? _Problem.empty
        : name.runes.length > displayNameLimit
        ? _Problem.tooLong
        : null;
    setState(() {
      _problem = problem;
      _failure = null;
      _busy = problem == null;
    });
    if (problem != null) {
      // Once the error is drawn: on the web, with the accessibility tree on,
      // a field taken back in the same frame can stop receiving the typing.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
      return;
    }
    widget.onBusy?.call(true);
    try {
      await _gate.save(name!, onSaved: _saved);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failure = error;
      });
      widget.onBusy?.call(false);
      widget.onRefused?.call();
    }
  }

  Future<void> _saved() async {
    if (!mounted) return;
    setState(() => _done = true);
    // The page is left at once: the button alone might not be read.
    SemanticsService.sendAnnouncement(
      View.of(context),
      AppLocalizations.of(context).nameSaved,
      Directionality.of(context),
    ).ignore();
    await widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final failure = _failure;
    final signInAgain =
        failure != null && failureAction(failure) == FailureAction.signIn;
    final problem = switch (_problem) {
      null => null,
      _Problem.empty => labels.nameErrorEmpty,
      _Problem.tooLong => labels.nameErrorTooLong(displayNameLimit),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BigFieldLabel(labels.nameFieldLabel),
        Semantics(
          // Its own node: without it the field covers the button for a screen
          // reader (#10).
          container: true,
          label: labels.nameFieldLabel,
          validationResult: problem == null
              ? SemanticsValidationResult.none
              : SemanticsValidationResult.invalid,
          child: TextField(
            key: const ValueKey('name-field'),
            controller: _text,
            focusNode: _focus,
            // Not `enabled`: a disabled field drops the focus and the keyboard.
            readOnly: _busy,
            autofocus: widget.autofocus,
            keyboardType: TextInputType.name,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            autofillHints: const [AutofillHints.nickname],
            style: theme.textTheme.bodyLarge?.copyWith(fontSize: 18),
            decoration: InputDecoration(
              contentPadding: const EdgeInsets.all(20),
              // Announced when it appears: the field's own error text is not.
              error: problem == null
                  ? null
                  : Semantics(
                      liveRegion: true,
                      child: Text(
                        problem,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
            ),
            onChanged: _onTyped,
            // Keeps the focus: the default drops it.
            onEditingComplete: () {},
            onSubmitted: (_) => _save(),
          ),
        ),
        if (failure != null) ...[
          const SizedBox(height: TiedSpacing.lg),
          StateCard(
            title: labels.errorNotSavedTitle,
            message: failureText(labels, failure),
            actionLabel: signInAgain ? labels.errorSignInAgain : null,
            onAction: signInAgain
                ? () => ref.read(authClientProvider).signOut()
                : null,
          ),
        ],
        const SizedBox(height: TiedSpacing.lg),
        SizedBox(
          width: double.infinity,
          child: TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('name-save'),
              style: bigButtonStyle(theme, working: _busy),
              onPressed: _busy ? null : _save,
              child: _done
                  ? ButtonStatus(labels.nameSaved, done: true)
                  : _busy
                  ? ButtonStatus(labels.nameSaving)
                  : Text(
                      failure != null &&
                              failureAction(failure) == FailureAction.retry
                          ? labels.loadErrorRetry
                          : widget.action,
                    ),
            ),
          ),
        ),
      ],
    );
  }
}
