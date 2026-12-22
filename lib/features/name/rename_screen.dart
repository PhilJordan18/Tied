import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/member_avatars.dart';
import '../../data/profile_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../session/name_gate.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart' show SignInLayout;
import 'name_form.dart';

/// Changes the display name, from the profile (#15). The content of a page:
/// the host provides the back control and leaves the page in [onSaved].
class RenameScreen extends ConsumerStatefulWidget {
  const RenameScreen({super.key, required this.onSaved});

  final VoidCallback onSaved;

  @override
  ConsumerState<RenameScreen> createState() => _RenameScreenState();
}

class _RenameScreenState extends ConsumerState<RenameScreen> {
  String? _typed;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final gate = ref.watch(nameGateProvider);
    return ListView(
      padding: const EdgeInsets.all(TiedSpacing.lg),
      children: [
        Semantics(
          header: true,
          child: Text(
            labels.nameLabel.toUpperCase(),
            semanticsLabel: labels.nameLabel,
            style: Theme.of(context).textTheme.headlineLarge,
          ),
        ),
        const SizedBox(height: TiedSpacing.lg),
        ExcludeSemantics(
          child: Align(
            alignment: Alignment.centerLeft,
            child: ListenableBuilder(
              listenable: gate,
              builder: (context, _) => MemberAvatar(
                initial: initialOf(cleanDisplayName(_typed ?? gate.name ?? '')),
                kind: AvatarKind.viewer,
                size: 96,
              ),
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.lg),
        Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: SignInLayout.formWidth,
            child: NameForm(
              action: labels.nameSave,
              autofocus: false,
              onTyped: (text) => setState(() => _typed = text),
              onSaved: () async => widget.onSaved(),
            ),
          ),
        ),
      ],
    );
  }
}
