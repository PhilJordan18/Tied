import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_tokens.dart';

/// What Tied keeps about a person and who sees it (#175). Philippe approved
/// this text: a change of what the app stores or sends changes it too, and
/// goes back to them.
class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key, required this.back});

  /// Names where it leads: the sign-in, or the profile once signed in.
  final Widget back;

  static const double textWidth = 640;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(
        top: TiedSpacing.xl,
        bottom: TiedSpacing.sm,
      ),
      child: Semantics(
        header: true,
        child: Text(
          title.toUpperCase(),
          semanticsLabel: title,
          style: theme.textTheme.titleLarge,
        ),
      ),
    );
    Widget text(String text) => Padding(
      padding: const EdgeInsets.only(bottom: TiedSpacing.sm),
      child: Text(text, style: theme.textTheme.bodyLarge),
    );
    // Primary: the keyboard scrolls it with nothing focused.
    return SingleChildScrollView(
      primary: true,
      padding: const EdgeInsets.fromLTRB(
        TiedSpacing.xl,
        TiedSpacing.sm,
        TiedSpacing.xl,
        TiedSpacing.xl * 2,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: textWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerLeft, child: back),
              const SizedBox(height: TiedSpacing.sm),
              PageHeading(title: labels.privacyTitle),
              const SizedBox(height: TiedSpacing.md),
              text(labels.privacyIntro),
              section(labels.privacyKeepTitle),
              text(labels.privacyKeep),
              section(labels.privacySeeTitle),
              text(labels.privacySeeName),
              text(labels.privacySeeDatabase),
              section(labels.privacyServicesTitle),
              for (final (name, use) in [
                ('Supabase', labels.privacyServiceAccount),
                ('Resend', labels.privacyServiceEmail),
                ('Railway', labels.privacyServiceSite),
                ('TMDB', labels.privacyServiceTitles),
                ('TMDB', labels.privacyServicePosters),
                ('Google Fonts', labels.privacyServiceFonts),
              ])
                _Service(name: name, use: use),
              const SizedBox(height: TiedSpacing.md),
              text(labels.privacyIpAddress),
              section(labels.privacyCopiesTitle),
              text(labels.privacyCopies),
              section(labels.privacyLeaveTitle),
              text(labels.privacyLeave),
              text(labels.privacyLeaveLimits),
              section(labels.privacyQuestionTitle),
              text(labels.privacyQuestion),
            ],
          ),
        ),
      ),
    );
  }
}

/// A service Tied relies on, and what for: one stop for a screen reader.
class _Service extends StatelessWidget {
  const _Service({required this.name, required this.use});

  final String name;
  final String use;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyLarge;
    final title = Text(
      name,
      style: theme.textTheme.titleMedium?.copyWith(fontSize: 16),
    );
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
        ),
        // A large text puts the use under the name.
        child: scale >= 1.3
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  Text(use, style: style),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 112 * scale, child: title),
                  const SizedBox(width: TiedSpacing.md),
                  Expanded(child: Text(use, style: style)),
                ],
              ),
      ),
    );
  }
}
