import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../l10n/episode_format.dart';
import '../theme/tied_theme.dart';
import 'dashed_border.dart';

/// The first letter of [name], for an avatar; empty without a name.
String initialOf(String? name) =>
    (name ?? '').characters.take(1).toString().toUpperCase();

/// Who an avatar stands for. Each kind has its own shape, so the difference
/// does not rest on hue: the viewer is ringed, an absent member is a dashed
/// outline with no fill.
enum AvatarKind { viewer, member, absent }

/// A member's avatar: an initial on a disc.
class MemberAvatar extends StatelessWidget {
  const MemberAvatar({
    super.key,
    required this.initial,
    this.kind = AvatarKind.member,
    this.size = 26,
  });

  final String initial;
  final AvatarKind kind;

  /// The diameter at the default text size.
  final double size;

  /// The initial grows with the text of the person, up to half as large
  /// again, and the disc with it.
  static double scaled(BuildContext context, double size) =>
      size * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);

  @override
  Widget build(BuildContext context) {
    final size = scaled(context, this.size);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final viewer = kind == AvatarKind.viewer;
    // The viewer's disc is smaller, inside a ring of the same colour.
    final ring = viewer ? size * 0.06 : 0.0;
    final letter = Text(
      initial,
      textScaler: TextScaler.noScaling,
      style: theme.textTheme.titleSmall?.copyWith(
        color: switch (kind) {
          AvatarKind.viewer => palette.onAccent,
          AvatarKind.member => palette.onAvatar,
          AvatarKind.absent => palette.onSurfaceMuted,
        },
        fontSize: size * (viewer ? 0.4 : 0.46),
        height: 1,
      ),
    );
    if (kind == AvatarKind.absent) {
      return DashedBorder(
        color: palette.onSurfaceMuted,
        radius: size / 2,
        child: SizedBox.square(
          dimension: size,
          child: Center(child: letter),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(ring),
      decoration: viewer
          ? BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: palette.accent, width: ring),
            )
          : null,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: viewer ? palette.accent : palette.avatarFill,
        ),
        child: letter,
      ),
    );
  }
}

/// One member in a [MemberAvatarStack].
typedef AvatarMember = ({String name, AvatarKind kind});

/// Overlapping avatars; each is ringed in [ringColor] so discs stay apart.
/// The viewer always comes last, on top. Past four members, three are drawn
/// and the others counted: "+2". A screen reader hears one label that names
/// the members.
class MemberAvatarStack extends StatelessWidget {
  const MemberAvatarStack({
    super.key,
    required this.members,
    required this.ringColor,
    this.size = 26,
  });

  final List<AvatarMember> members;
  final Color ringColor;
  final double size;

  static bool _isViewer(AvatarMember member) =>
      member.kind == AvatarKind.viewer;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final viewer = members.where(_isViewer);
    final others = members.where((member) => !_isViewer(member));
    final shown = [
      ...members.length > 4 ? others.take(3 - viewer.length) : others,
      ...viewer,
    ];
    final more = members.length - shown.length;
    final size = MemberAvatar.scaled(context, this.size);
    const ring = 2.0;
    final step = size - 4;
    return Semantics(
      label: labels.membersLabel(
        labels.listOf([
          for (final member in shown)
            switch (member.kind) {
              AvatarKind.viewer => labels.memberYou(member.name),
              AvatarKind.absent => labels.memberAbsent(member.name),
              AvatarKind.member => member.name,
            },
          if (more > 0) labels.membersMoreSpoken(more),
        ]),
      ),
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: step * (shown.length - 1) + size + ring * 2,
              height: size + ring * 2,
              child: Stack(
                children: [
                  for (final (i, member) in shown.indexed)
                    Positioned(
                      left: step * i,
                      child: Container(
                        padding: const EdgeInsets.all(ring),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: ringColor,
                        ),
                        child: MemberAvatar(
                          initial: initialOf(member.name),
                          kind: member.kind,
                          size: this.size,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (more > 0)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  labels.membersMore(more),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
