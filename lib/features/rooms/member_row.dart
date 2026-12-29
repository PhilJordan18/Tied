import 'package:material_ui/material_ui.dart';

import '../../components/member_avatars.dart';
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';

/// Someone of the room, in a list.
class MemberRow extends StatelessWidget {
  const MemberRow({
    super.key,
    required this.member,
    required this.viewer,
    this.focusNode,
    this.remove,
    this.role = true,
  });

  final Member member;
  final bool viewer;
  final FocusNode? focusNode;

  /// Whether it says who runs the room, instead of since when they are in it.
  final bool role;

  /// The button that removes them, or null.
  final Widget? remove;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final who = MergeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: MemberAvatar(
              initial: initialOf(member.displayName),
              kind: viewer ? AvatarKind.viewer : AvatarKind.member,
              size: 34,
            ),
          ),
          const SizedBox(width: TiedSpacing.md),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  viewer
                      ? labels.memberYou(member.displayName)
                      : member.displayName,
                  style: theme.textTheme.titleMedium,
                ),
                Text(switch (member.role) {
                  MemberRole.creator when role => labels.memberCreated,
                  _ => labels.memberSince(
                    MaterialLocalizations.of(context)
                        .formatMonthYear(member.since.toLocal()),
                  ),
                }, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
    final remove = this.remove;
    if (remove == null) return ReadRow(focusNode: focusNode, child: who);
    // The button goes under a name that needs the whole width.
    return _card(
      context,
      SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: TiedSpacing.sm,
          runSpacing: TiedSpacing.sm,
          children: [who, remove],
        ),
      ),
    );
  }
}

/// A line that is only read: a stop for the keyboard, which scrolls the list by
/// moving through it.
class ReadRow extends StatelessWidget {
  const ReadRow({super.key, this.focusNode, required this.child});

  final FocusNode? focusNode;
  final Widget child;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: TiedFocusRing(
      radius: TiedRadii.card,
      child: Focus(focusNode: focusNode, child: _card(context, child)),
    ),
  );
}

Widget _card(BuildContext context, Widget child) => Container(
  width: double.infinity,
  constraints: const BoxConstraints(minHeight: TiedSizes.selectorRow),
  padding: const EdgeInsets.symmetric(
    horizontal: TiedSpacing.md,
    vertical: TiedSpacing.sm,
  ),
  alignment: Alignment.centerLeft,
  decoration: BoxDecoration(
    color: Theme.of(context).colorScheme.surfaceContainer,
    borderRadius: BorderRadius.circular(TiedRadii.card),
  ),
  child: child,
);
