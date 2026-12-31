import 'package:material_ui/material_ui.dart';

import '../../components/dashed_border.dart';
import '../../components/member_avatars.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';

// The parts that confirming (#47) and correcting (#51) a session share.

/// How an episode of the grid stands.
enum CellState { selected, roomSeen, notMine, notSeen }

/// One episode of the grid: a 48 px toggle. Its four states differ by fill,
/// outline and mark, never by colour alone (notes §3).
class EpisodeCell extends StatelessWidget {
  const EpisodeCell({
    super.key,
    required this.number,
    required this.state,
    required this.palette,
    required this.onTap,
  });

  final int number;
  final CellState state;
  final TiedPalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final (fill, ink) = switch (state) {
      CellState.selected => (palette.accent, palette.onAccent),
      CellState.roomSeen => (palette.avatarFill, palette.onAvatar),
      _ => (palette.background, palette.onSurface),
    };
    // Grows with the text, and shrinks to fit the 48 px square, clear of its
    // outline.
    final text = Padding(
      padding: const EdgeInsets.all(TiedSpacing.xs),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$number',
              style: theme.textTheme.titleMedium?.copyWith(color: ink),
            ),
            // The room saw it; dashes add "not you".
            if (state == CellState.roomSeen || state == CellState.notMine)
              Icon(Icons.check, size: 14, color: ink),
          ],
        ),
      ),
    );
    final shape = switch (state) {
      CellState.notMine => DashedBorder(
        color: palette.onSurfaceMuted,
        radius: TiedRadii.control,
        child: Center(child: text),
      ),
      CellState.notSeen => DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(
            color: palette.onSurfaceMuted,
            width: TiedSizes.stateOutline,
          ),
          borderRadius: BorderRadius.circular(TiedRadii.control),
        ),
        child: Center(child: text),
      ),
      _ => Center(child: text),
    };
    return Semantics(
      button: true,
      enabled: onTap != null,
      selected: state == CellState.selected,
      label: labels.sessionCell(number, switch (state) {
        CellState.selected => labels.sessionCellSelected,
        CellState.roomSeen => labels.sessionCellRoomSeen,
        CellState.notMine => labels.sessionCellNotMine,
        CellState.notSeen => labels.sessionCellNotSeen,
      }),
      excludeSemantics: true,
      onTap: onTap,
      child: TiedFocusRing(
        child: SizedBox.square(
          dimension: TiedSizes.episodeCell,
          child: Material(
            color: fill,
            borderRadius: BorderRadius.circular(TiedRadii.control),
            child: InkWell(
              borderRadius: BorderRadius.circular(TiedRadii.control),
              onTap: onTap,
              child: shape,
            ),
          ),
        ),
      ),
    );
  }
}

/// A member of the room, checked when they were there. The whole row toggles;
/// unchecked, it says what that means for them.
class AttendeeRow extends StatelessWidget {
  const AttendeeRow({
    super.key,
    required this.name,
    required this.you,
    required this.checked,
    required this.subtitle,
    required this.onChanged,
    this.was,
    this.fixed = false,
  });

  /// Shown but not changeable, as someone who left: only the box is dimmed,
  /// the words stay readable.
  final bool fixed;

  final String name;
  final bool you;
  final bool checked;
  final Widget? subtitle;

  /// Struck through after the name: how it was before a correction (#51).
  final String? was;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final palette = TiedTheme.of(context).palette;
    final fill = Theme.of(context).colorScheme.surfaceContainer;
    final tile = CheckboxListTile(
      value: checked,
      controlAffinity: ListTileControlAffinity.leading,
      onChanged: onChanged == null ? null : (on) => onChanged!(on ?? false),
      secondary: ExcludeSemantics(
        child: MemberAvatar(initial: initialOf(name)),
      ),
      title: Text.rich(
        // The old state is said, not only struck through.
        semanticsLabel: was == null
            ? null
            : [
                you
                    ? [name, labels.sessionYou].join(labels.sessionSeparator)
                    : name,
                labels.historyBefore(was!.toLowerCase()),
              ].join(labels.listSeparator),
        TextSpan(
          style: fixed
              ? Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: palette.onSurface)
              : null,
          text: you
              ? [name, labels.sessionYou].join(labels.sessionSeparator)
              : name,
          children: [
            if (was case final was?) ...[
              // The space is not struck through.
              const TextSpan(text: ' '),
              TextSpan(
                text: was,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  decoration: TextDecoration.lineThrough,
                  color: palette.onSurfaceMuted,
                ),
              ),
            ],
          ],
        ),
      ),
      subtitle: fixed && subtitle != null
          ? DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.bodySmall!
                  .copyWith(color: palette.onSurfaceMuted),
              child: subtitle!,
            )
          : subtitle,
    );
    return TiedFocusRing(
      radius: TiedRadii.card,
      // The same widgets both ways, or the line loses the keyboard when its box
      // changes; a ticked line has no dashes, which mean "absent".
      child: DashedBorder(
        color: checked ? null : palette.onSurfaceMuted,
        radius: TiedRadii.card,
        child: Material(
          color: checked ? fill : palette.background,
          borderRadius: BorderRadius.circular(TiedRadii.card),
          clipBehavior: Clip.antiAlias,
          child: tile,
        ),
      ),
    );
  }
}

/// [now], then [before] struck through, said as "now, instead of before".
class StruckLine extends StatelessWidget {
  const StruckLine({
    super.key,
    required this.now,
    this.before,
    this.said,
    this.saidBefore,
  });

  final String now;
  final String? before;

  /// What a screen reader says for [now] and [before], when not the same.
  final String? said;
  final String? saidBefore;

  @override
  Widget build(BuildContext context) {
    final before = this.before;
    if (before == null) return Text(now, semanticsLabel: said);
    final labels = AppLocalizations.of(context);
    return Text.rich(
      TextSpan(
        text: now,
        children: [
          // The space is not struck through.
          const TextSpan(text: ' '),
          TextSpan(
            text: before,
            style: DefaultTextStyle.of(context).style.copyWith(
              decoration: TextDecoration.lineThrough,
              color: TiedTheme.of(context).palette.onSurfaceMuted,
            ),
          ),
        ],
      ),
      semanticsLabel: labels.correctInsteadOf(
        said ?? now,
        saidBefore ?? before,
      ),
    );
  }
}
