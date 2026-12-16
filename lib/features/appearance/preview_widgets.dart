import 'package:material_ui/material_ui.dart';

import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';

/// Small pieces drawn by the appearance preview and the reference screen.
/// They are stand-ins until the shared components (#6) exist.

/// A member's avatar: initials on a disc. The viewer takes the accent.
class PreviewAvatar extends StatelessWidget {
  const PreviewAvatar({
    super.key,
    required this.initial,
    this.viewer = false,
    this.size = 26,
  });

  final String initial;
  final bool viewer;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: viewer ? palette.accent : palette.avatarFill,
      ),
      child: Text(
        initial,
        textScaler: TextScaler.noScaling,
        style: theme.textTheme.titleSmall?.copyWith(
          color: viewer ? palette.onAccent : palette.onAvatar,
          fontSize: size * 0.46,
          height: 1,
        ),
      ),
    );
  }
}

/// Overlapping avatars; each is ringed in [ringColor] so discs stay apart.
class PreviewAvatarStack extends StatelessWidget {
  const PreviewAvatarStack({
    super.key,
    required this.initials,
    required this.viewerIndex,
    required this.ringColor,
    this.size = 26,
  });

  final List<String> initials;
  final int viewerIndex;
  final Color ringColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    const ring = 2.0;
    final step = size - 4;
    return SizedBox(
      width: step * (initials.length - 1) + size + ring * 2,
      height: size + ring * 2,
      child: Stack(
        children: [
          for (var i = 0; i < initials.length; i++)
            Positioned(
              left: step * i,
              child: Container(
                padding: const EdgeInsets.all(ring),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ringColor,
                ),
                child: PreviewAvatar(
                  initial: initials[i],
                  viewer: i == viewerIndex,
                  size: size,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The resume pill: the accent, fully rounded.
class PreviewPill extends StatelessWidget {
  const PreviewPill({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tied = TiedTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: TiedSpacing.lg,
        vertical: TiedSpacing.sm,
      ),
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: tied.palette.accent,
      ),
      child: Text(label.toUpperCase(), style: tied.pill),
    );
  }
}
