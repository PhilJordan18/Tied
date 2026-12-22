import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart';
import 'name_form.dart';
import 'name_motion.dart';

/// Asks a new person for their display name, once (#15).
class NameScreen extends ConsumerStatefulWidget {
  const NameScreen({super.key});

  @override
  ConsumerState<NameScreen> createState() => _NameScreenState();
}

class _NameScreenState extends ConsumerState<NameScreen>
    with TickerProviderStateMixin {
  // Keeps the text when the window goes from one pane to two.
  final _form = GlobalKey<NameFormState>();
  late final _motion = NameMotion(this);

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
    super.dispose();
  }

  void _signOut() {
    // Not while the name is on its way.
    if (_form.currentState?.busy ?? false) return;
    ref.read(authClientProvider).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return SignInLayout(
      knot: _motion,
      form: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          BigHeading(labels.nameTitle),
          const SizedBox(height: TiedSpacing.xl),
          NameForm(
            key: _form,
            action: labels.nameContinue,
            // On a phone the keyboard would cover the page before it is seen.
            autofocus: switch (defaultTargetPlatform) {
              TargetPlatform.android || TargetPlatform.iOS => false,
              _ => true,
            },
            onTyped: _motion.typed,
            onRefused: _motion.refused,
            onSaved: _motion.saved,
          ),
          const SizedBox(height: TiedSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: TiedFocusRing(
              child: TextButton(
                key: const ValueKey('name-sign-out'),
                onPressed: _signOut,
                child: Text(labels.authSignOut),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
