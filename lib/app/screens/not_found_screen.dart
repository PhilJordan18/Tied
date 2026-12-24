import 'package:material_ui/material_ui.dart';

import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../../l10n/app_localizations.dart';
import '../shell_strings.dart';
import 'placeholder_screen.dart';

/// Shown for an address that leads nowhere, instead of a blank page.
class NotFoundScreen extends StatelessWidget {
  const NotFoundScreen({
    super.key,
    required this.labels,
    required this.homeLabel,
    required this.onHome,
  });

  final AppLocalizations labels;
  final String homeLabel;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Title(
      title: labels.pageTitle(labels.shellNotFoundTitle),
      color: theme.colorScheme.surface,
      child: Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(TiedSpacing.lg),
            children: [
              PageHeading(title: labels.shellNotFoundTitle),
              const SizedBox(height: TiedSpacing.xs),
              Text(
                labels.shellNotFoundBody,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: TiedSpacing.lg),
              Align(
                alignment: Alignment.centerLeft,
                child: TiedFocusRing(
                  child: FilledButton(
                    onPressed: onHome,
                    child: Text(homeLabel),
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
