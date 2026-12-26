import 'package:material_ui/material_ui.dart';

import '../data/join_requests_repository.dart';
import '../l10n/app_localizations.dart';
import '../theme/tied_focus_ring.dart';
import '../theme/tied_tokens.dart';
import 'dashed_border.dart';

/// A room the person asked to join: not theirs yet, so only an outline.
class WaitingCard extends StatelessWidget {
  const WaitingCard({super.key, required this.request, required this.onTap});

  final MyJoinRequest request;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TiedFocusRing(
      radius: TiedRadii.card,
      child: MergeSemantics(
        key: ValueKey('request-card-${request.id}'),
        child: DashedBorder(
          color: theme.colorScheme.onSurfaceVariant,
          radius: TiedRadii.card,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(TiedRadii.card),
              onTap: onTap,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(TiedSpacing.lg),
                child: Semantics(
                  button: true,
                  child: Row(
                    spacing: TiedSpacing.sm,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: TiedSpacing.xs,
                          children: [
                            Text(
                              request.roomName,
                              style: theme.textTheme.titleLarge,
                            ),
                            Text(
                              AppLocalizations.of(context).roomsWaiting,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
