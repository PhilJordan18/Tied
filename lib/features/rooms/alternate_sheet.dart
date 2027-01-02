import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart';
import '../../components/member_avatars.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import 'confirm_sheet.dart';

/// A waiting title, as the preview of #42 shows it.
/// [by] is said as in the playlist ("par Lina", "par toi"); [name] gives the
/// initial.
typedef AlternateRow = ({String id, String title, String name, String by});

/// The order before and after, then Apply (#42, and #43 with [title]). True when the person applies.
/// Nothing is sent from here, and nobody else sees it.
Future<bool> askToAlternate(
  BuildContext context,
  List<AlternateRow> before,
  List<String> order, {
  String? title,
}) async =>
    await showTiedSheet<bool>(
      context,
      AlternateSheet(before: before, order: order, title: title),
    ) ??
    false;

class AlternateSheet extends StatelessWidget {
  const AlternateSheet({
    super.key,
    required this.before,
    required this.order,
    this.title,
  });

  /// Alternate by default; Shuffle for #43.
  final String? title;

  final List<AlternateRow> before;

  /// The IDs of [before], in their new order.
  final List<String> order;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final byId = {for (final row in before) row.id: row};
    final was = {for (var i = 0; i < before.length; i++) before[i].id: i};
    final same = [
      for (var i = 0; i < before.length; i++) before[i].id == order[i],
    ].every((kept) => kept);

    Widget heading(String text) => Semantics(
      header: true,
      child: Text(
        text.toUpperCase(),
        semanticsLabel: text,
        style: theme.textTheme.titleMedium,
      ),
    );

    return ChoiceSheet(
      title: title ?? labels.alternate,
      children: [
        if (same)
          Text(labels.alternateSame, style: theme.textTheme.bodyLarge)
        else ...[
          heading(labels.alternateBefore),
          for (final (i, row) in before.indexed)
            MergeSemantics(
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(
                      labels.alternateBeforeRow(i + 1, row.title),
                      semanticsLabel: labels.alternateRowSpoken(
                        i + 1,
                        row.title,
                        row.by,
                      ),
                    ),
                  ),
                  const SizedBox(width: TiedSpacing.sm),
                  // A third of the row, against the right edge; a long name wraps.
                  Expanded(
                    child: ExcludeSemantics(
                      child: Text(
                        row.by,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: palette.onSurfaceMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: TiedSpacing.sm),
          heading(labels.alternateAfter),
          for (final (i, id) in order.indexed)
            _After(
              key: ValueKey('alternate-after-$id'),
              rank: i + 1,
              row: byId[id]!,
              moved: was[id]! - i,
            ),
        ],
        const SizedBox(height: TiedSpacing.sm),
        if (!same)
          TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('alternate-apply'),
              style: bigButtonStyle(theme),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(labels.alternateApply, textAlign: TextAlign.center),
            ),
          ),
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('alternate-cancel'),
            // The safe choice: a second Enter does not change the room's order.
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(
              same ? labels.sheetClose : labels.sheetCancel,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }
}

/// A row of the new order. [moved] is how many places it goes up; below zero,
/// down.
class _After extends StatelessWidget {
  const _After({
    super.key,
    required this.rank,
    required this.row,
    required this.moved,
  });

  final int rank;
  final AlternateRow row;
  final int moved;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final how = switch (moved) {
      > 0 => labels.alternateUp(moved),
      < 0 => labels.alternateDown(-moved),
      _ => null,
    };
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.all(TiedSpacing.md),
        decoration: BoxDecoration(
          // The palette has two grounds: the sheet has one, the cards the other.
          color: palette.background,
          borderRadius: BorderRadius.circular(TiedRadii.card),
        ),
        child: Row(
          spacing: TiedSpacing.md,
          children: [
            ExcludeSemantics(
              child: Text('$rank', style: theme.textTheme.headlineSmall),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.title,
                    semanticsLabel: labels.alternateRowSpoken(
                      rank,
                      row.title,
                      row.by,
                    ),
                    style: theme.textTheme.titleMedium,
                  ),
                  if (how != null)
                    Text(
                      how,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: palette.onSurfaceMuted,
                      ),
                    ),
                ],
              ),
            ),
            ExcludeSemantics(
              child: MemberAvatar(initial: initialOf(row.name), size: 34),
            ),
          ],
        ),
      ),
    );
  }
}
