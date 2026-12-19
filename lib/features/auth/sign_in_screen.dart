import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/auth_client.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import 'sign_in_flow.dart';

/// Sign-up and sign-in on one page (#14): an e-mail address, then the code
/// received at it. No password and no return link.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  /// Wider than this, the form stays a column in the middle of the window.
  static const double maxWidth = 480;

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  final _code = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  String get _language => Localizations.localeOf(context).languageCode;

  void _request() => ref
      .read(signInProvider.notifier)
      .requestCode(_email.text, languageCode: _language);

  void _verify() => ref.read(signInProvider.notifier).verify(_code.text);

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(signInProvider);
    final flow = ref.read(signInProvider.notifier);
    // A new code step starts with an empty field.
    ref.listen(signInProvider.select((state) => state.email), (_, _) {
      _code.clear();
    });
    final error = switch (state.failure) {
      null => null,
      AuthFailureKind.invalidEmail => labels.authErrorInvalidEmail,
      AuthFailureKind.wrongOrExpiredCode => labels.authErrorWrongCode,
      AuthFailureKind.tooManyRequests => labels.authErrorTooManyRequests,
      AuthFailureKind.unreachable => labels.authErrorUnreachable,
      AuthFailureKind.unexpected => labels.authErrorUnexpected,
    };
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // Announced when it appears: the field's own error text is not.
    final errorLine = error == null
        ? null
        : Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          );
    final email = state.email;

    Widget heading(String title) => Semantics(
      header: true,
      child: Text(
        title.toUpperCase(),
        semanticsLabel: title,
        style: theme.textTheme.headlineLarge,
      ),
    );

    // Drawn above the field, as in the mock-up. The field below is named
    // with the same text for a screen reader, so this one is not read twice.
    Widget fieldLabel(String label) => Padding(
      padding: const EdgeInsets.only(bottom: TiedSpacing.sm),
      child: ExcludeSemantics(
        child: Text(label, style: theme.textTheme.titleMedium),
      ),
    );

    final List<Widget> children;
    if (email == null) {
      children = [
        heading(labels.authTitle),
        const SizedBox(height: TiedSpacing.xs),
        Text(labels.authIntro, style: muted),
        const SizedBox(height: TiedSpacing.xl),
        fieldLabel(labels.authEmailLabel),
        Semantics(
          label: labels.authEmailLabel,
          child: TextField(
            key: const ValueKey('auth-email'),
            controller: _email,
            // Not `enabled`: a disabled field drops the focus and the keyboard.
            readOnly: state.busy,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.send,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.email],
            decoration: InputDecoration(
              hintText: labels.authEmailHint,
              error: errorLine,
            ),
            // Keeps the focus: the default drops it, and after a refusal the
            // person would have to find the field again.
            onEditingComplete: () {},
            onSubmitted: (_) => _request(),
          ),
        ),
        const SizedBox(height: TiedSpacing.lg),
        TiedFocusRing(
          child: FilledButton(
            key: const ValueKey('auth-request'),
            onPressed: state.busy ? null : _request,
            child: Text(
              state.busy ? labels.authRequestingCode : labels.authRequestCode,
            ),
          ),
        ),
      ];
    } else {
      final waiting = state.resendIn > 0;
      children = [
        heading(labels.authCodeTitle),
        const SizedBox(height: TiedSpacing.xs),
        // Focus goes to the field: without this a screen reader never says
        // that a code was sent, or where.
        Semantics(
          liveRegion: true,
          child: Text(labels.authCodeIntro(email), style: muted),
        ),
        const SizedBox(height: TiedSpacing.xl),
        fieldLabel(labels.authCodeLabel),
        Semantics(
          label: labels.authCodeLabel,
          child: TextField(
            key: const ValueKey('auth-code'),
            controller: _code,
            // Not `enabled`: a disabled field drops the focus and the keyboard.
            readOnly: state.busy,
            autofocus: true,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.oneTimeCode],
            // A pasted code may carry spaces; they are removed on submit.
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[\d\s]')),
            ],
            decoration: InputDecoration(error: errorLine),
            // Keeps the focus: the default drops it, and after a refusal the
            // person would have to find the field again.
            onEditingComplete: () {},
            onSubmitted: (_) => _verify(),
          ),
        ),
        const SizedBox(height: TiedSpacing.lg),
        TiedFocusRing(
          child: ListenableBuilder(
            listenable: _code,
            builder: (context, _) => FilledButton(
              key: const ValueKey('auth-verify'),
              onPressed: state.busy || normalizedCode(_code.text) == null
                  ? null
                  : _verify,
              child: Text(
                state.verifying ? labels.authVerifying : labels.authVerify,
              ),
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.sm),
        TiedFocusRing(
          child: TextButton(
            key: const ValueKey('auth-resend'),
            onPressed: state.busy || waiting
                ? null
                : () => flow.resend(languageCode: _language),
            child: waiting
                ? Text(
                    labels.authResendIn(state.resendIn),
                    semanticsLabel: labels.authResendInSpoken(state.resendIn),
                  )
                : Text(labels.authResend),
          ),
        ),
        TiedFocusRing(
          child: TextButton(
            key: const ValueKey('auth-change-address'),
            onPressed: state.busy ? null : flow.changeAddress,
            child: Text(labels.authChangeAddress),
          ),
        ),
      ];
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: SignInScreen.maxWidth),
        child: AutofillGroup(
          // Not a lazy list: every control must exist for Tab to
          // reach it, even below the fold at a large text size.
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(TiedSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final child in children)
                  // Buttons take the width of the column.
                  child is TiedFocusRing
                      ? SizedBox(width: double.infinity, child: child)
                      : child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
