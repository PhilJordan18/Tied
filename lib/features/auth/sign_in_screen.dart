import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart';
import '../../data/auth_client.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import 'sign_in_flow.dart';
import 'sign_in_layout.dart';
import 'sign_in_motion.dart';

/// Sign-up and sign-in on one page (#14): an e-mail address, then the code
/// received at it. No password and no return link.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key, required this.onPrivacy});

  /// Opens what Tied keeps (#175), before an address is given.
  final VoidCallback onPrivacy;

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen>
    with TickerProviderStateMixin {
  final _email = TextEditingController();
  final _code = TextEditingController();

  // Keeps the focus when the window goes from one pane to two.
  final _form = GlobalKey();

  // Back from the code step: the field that had the focus is gone.
  bool _addressAgain = false;

  late final _motion = SignInMotion(this);
  int _digits = 0;

  @override
  void initState() {
    super.initState();
    _code.addListener(() {
      final digits = _code.text.replaceAll(RegExp(r'\s'), '').length;
      if (digits > _digits) _motion.digit();
      _digits = digits;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // iOS sets only the second one for its "Reduce Motion".
    _motion.still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
  }

  @override
  void dispose() {
    _motion.dispose();
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  String get _language => Localizations.localeOf(context).languageCode;

  void _request() => ref
      .read(signInProvider.notifier)
      .requestCode(_email.text, languageCode: _language);

  void _changeAddress() {
    _addressAgain = true;
    ref.read(signInProvider.notifier).changeAddress();
  }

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
    // Apart from the rest: the countdown changes the state every second.
    ref.listen(
      signInProvider.select((state) => state.busy && !state.signedIn),
      (_, waiting) => _motion.waiting = waiting,
    );
    ref.listen(signInProvider, (before, now) {
      if (now.signedIn && before?.signedIn != true) _motion.locked();
      if (now.failure != null && before?.verifying == true) _motion.refused();
    });
    final error = switch (state.failure) {
      null => null,
      AuthFailureKind.invalidEmail => labels.authErrorInvalidEmail,
      AuthFailureKind.noAccess => labels.authErrorNoAccess,
      AuthFailureKind.wrongOrExpiredCode => labels.authErrorWrongCode,
      AuthFailureKind.tooManyRequests => labels.authErrorTooManyRequests,
      AuthFailureKind.unreachable => labels.authErrorUnreachable,
      AuthFailureKind.unexpected => labels.authErrorUnexpected,
    };
    final fieldText = theme.textTheme.bodyLarge?.copyWith(fontSize: 18);
    final primary = bigButtonStyle(theme);
    final working = bigButtonStyle(theme, working: true);
    // Lined up with the edges of the field.
    final link = TextButton.styleFrom(padding: EdgeInsets.zero);
    InputDecoration field(Widget? error) =>
        InputDecoration(error: error, contentPadding: const EdgeInsets.all(20));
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

    final List<Widget> children;
    if (email == null) {
      children = [
        BigHeading(labels.authTitle),
        const SizedBox(height: TiedSpacing.xl),
        BigFieldLabel(labels.authEmailLabel),
        Semantics(
          label: labels.authEmailLabel,
          child: TextField(
            key: const ValueKey('auth-email'),
            controller: _email,
            // Not `enabled`: a disabled field drops the focus and the keyboard.
            readOnly: state.busy,
            // On a phone the keyboard would cover the page before it is seen.
            autofocus: switch (defaultTargetPlatform) {
              TargetPlatform.android || TargetPlatform.iOS => _addressAgain,
              _ => true,
            },
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.send,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.email],
            style: fieldText,
            decoration: field(errorLine),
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
            style: state.busy ? working : primary,
            onPressed: state.busy ? null : _request,
            child: state.busy
                ? ButtonStatus(labels.authRequestingCode)
                : Text(labels.authRequestCode),
          ),
        ),
        const SizedBox(height: TiedSpacing.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: TiedFocusRing(
            child: TextButton(
              key: const ValueKey('auth-privacy'),
              style: link,
              onPressed: state.busy ? null : widget.onPrivacy,
              child: Text(
                labels.privacyTitle,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  decoration: TextDecoration.underline,
                  decorationColor: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ];
    } else {
      final waiting = state.resendIn > 0;
      children = [
        BigHeading(labels.authCodeTitle),
        const SizedBox(height: TiedSpacing.xl),
        // Says where the code went, so a mistyped address shows.
        BigFieldLabel(labels.authCodeLabel(email)),
        Semantics(
          label: labels.authCodeSpoken(email),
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
            style: fieldText,
            decoration: field(errorLine),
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
              style: state.verifying || state.signedIn ? working : primary,
              onPressed: state.busy || normalizedCode(_code.text) == null
                  ? null
                  : _verify,
              child: state.signedIn
                  ? ButtonStatus(labels.authSignedIn, done: true)
                  : state.verifying
                  ? ButtonStatus(labels.authVerifying)
                  : Text(labels.authVerify),
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.sm),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: TiedSpacing.lg,
            children: [
              TiedFocusRing(
                child: TextButton(
                  key: const ValueKey('auth-resend'),
                  style: link,
                  onPressed: state.busy || waiting
                      ? null
                      : () => flow.resend(languageCode: _language),
                  child: waiting
                      ? Text(
                          labels.authResendIn(state.resendIn),
                          semanticsLabel: labels.authResendInSpoken(
                            state.resendIn,
                          ),
                        )
                      : Text(labels.authResend),
                ),
              ),
              TiedFocusRing(
                child: TextButton(
                  key: const ValueKey('auth-change-address'),
                  style: link,
                  onPressed: state.busy ? null : _changeAddress,
                  child: Text(labels.authChangeAddress),
                ),
              ),
            ],
          ),
        ),
      ];
    }

    return SignInLayout(
      knot: _motion,
      // Not an `AutofillGroup`: when it goes away, the web engine removes the
      // field of the page that follows, and typing goes nowhere (#15).
      form: KeyedSubtree(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (order, child) in children.indexed)
              _motion.cascade(
                order,
                // Buttons take the width of the column.
                child is TiedFocusRing
                    ? SizedBox(width: double.infinity, child: child)
                    : child,
              ),
          ],
        ),
      ),
    );
  }
}
