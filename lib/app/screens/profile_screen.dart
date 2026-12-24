import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/member_avatars.dart';
import '../../features/appearance/appearance_strings.dart';
import '../../features/auth/sign_out_button.dart';
import '../../features/language/app_language.dart';
import '../../l10n/app_localizations.dart';
import '../../session/name_gate.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import 'placeholder_screen.dart';

/// The profile, opened from the avatar: the person's name, then a row per
/// setting with its value. The country and the other languages come with the
/// next slices of #15.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({
    super.key,
    required this.labels,
    required this.onName,
    required this.onAppearance,
    required this.onLanguage,
    required this.onPrivacy,
  });

  final AppLocalizations labels;
  final VoidCallback onName;
  final VoidCallback onAppearance;
  final VoidCallback onLanguage;
  final VoidCallback onPrivacy;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  @override
  void initState() {
    super.initState();
    // The question may have failed when the app started.
    final gate = ref.read(nameGateProvider);
    if (gate.state == NameState.unknown) gate.load();
  }

  @override
  Widget build(BuildContext context) {
    final labels = widget.labels;
    final theme = Theme.of(context);
    final gate = ref.watch(nameGateProvider);
    final language = Localizations.localeOf(context).languageCode;
    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: TiedSpacing.xl, bottom: 10),
      child: Semantics(
        header: true,
        child: Text(
          title.toUpperCase(),
          semanticsLabel: title,
          style: theme.textTheme.titleLarge,
        ),
      ),
    );
    return ListenableBuilder(
      listenable: gate,
      builder: (context, _) {
        final name = gate.name;
        return ListView(
          padding: const EdgeInsets.all(TiedSpacing.lg),
          children: [
            Row(
              children: [
                Expanded(
                  child: PageHeading(title: name ?? labels.shellProfile),
                ),
                // Decorative: a large text needs the width for the name.
                if (name != null &&
                    MediaQuery.textScalerOf(context).scale(1) < 1.5) ...[
                  const SizedBox(width: TiedSpacing.lg),
                  ExcludeSemantics(
                    child: MemberAvatar(
                      initial: initialOf(name),
                      kind: AvatarKind.viewer,
                      size: 44,
                    ),
                  ),
                ],
              ],
            ),
            // Without a name, the title already says it.
            if (name != null) section(labels.shellProfile),
            _Setting(
              key: const ValueKey('profile-name'),
              label: labels.nameLabel,
              value: name,
              onTap: widget.onName,
            ),
            section(labels.profileInterface),
            _Setting(
              key: const ValueKey('profile-language'),
              label: labels.profileInterfaceLanguage,
              value: language == AppLanguage.fr.code
                  ? labels.languageFrench
                  : labels.languageEnglish,
              onTap: widget.onLanguage,
            ),
            const SizedBox(height: TiedSpacing.md),
            _Setting(
              key: const ValueKey('profile-appearance'),
              label: labels.shellAppearance,
              value: labels.modeName(TiedTheme.of(context).mode),
              onTap: widget.onAppearance,
            ),
            const SizedBox(height: TiedSpacing.xl),
            _Setting(
              key: const ValueKey('profile-privacy'),
              label: labels.privacyTitle,
              value: null,
              onTap: widget.onPrivacy,
            ),
            const SizedBox(height: TiedSpacing.xl),
            const SignOutButton(),
          ],
        );
      },
    );
  }
}

/// A setting that opens its page, with its value in a pill.
class _Setting extends StatelessWidget {
  const _Setting({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = this.value;
    return TiedFocusRing(
      child: FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: theme.colorScheme.surfaceContainer,
          foregroundColor: theme.colorScheme.onSurface,
          minimumSize: const Size.fromHeight(TiedSizes.selectorRow),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(TiedRadii.card),
          ),
          textStyle: theme.textTheme.titleMedium,
        ),
        child: SizedBox(
          width: double.infinity,
          // Not a row: a large text puts the value under the label.
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: TiedSpacing.md,
            runSpacing: TiedSpacing.xs,
            children: [
              Text(label),
              if (value != null)
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: theme.colorScheme.primary,
                    shape: const StadiumBorder(),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: TiedSpacing.sm,
                    ),
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onPrimary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
