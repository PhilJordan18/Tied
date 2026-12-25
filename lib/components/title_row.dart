import 'package:material_ui/material_ui.dart';

import '../theme/tied_theme.dart';
import 'poster.dart';
import '../theme/tied_tokens.dart';

/// A title in a list: its poster, or a neutral tile with its initial, the
/// name, one line of detail and an optional tag, which goes under the text
/// when the text is large.
class TitleRow extends StatelessWidget {
  const TitleRow({
    super.key,
    required this.title,
    this.posterFile,
    this.detail,
    this.trailing,
  });

  final String title;

  /// `poster_path` of the work; null shows the tile (#204).
  final String? posterFile;

  /// Under the name: a text, or a label such as an episode range.
  final Widget? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    return Row(
      children: [
        Poster(
          file: posterFile,
          width: 38,
          height: 57,
          radius: TiedSpacing.xs,
          placeholder: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.avatarFill,
              borderRadius: BorderRadius.circular(TiedSpacing.xs),
            ),
            child: Text(
              title.characters.take(1).toString().toUpperCase(),
              textScaler: TextScaler.noScaling,
              style: theme.textTheme.titleMedium?.copyWith(
                color: palette.onAvatar,
              ),
            ),
          ),
        ),
        const SizedBox(width: TiedSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              if (detail != null)
                DefaultTextStyle.merge(
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: palette.onSurfaceMuted,
                  ),
                  child: detail!,
                ),
              if (trailing != null && largeText)
                Padding(
                  padding: const EdgeInsets.only(top: TiedSpacing.xs),
                  child: trailing,
                ),
            ],
          ),
        ),
        if (trailing != null && !largeText) ...[
          const SizedBox(width: TiedSpacing.sm),
          trailing!,
        ],
      ],
    );
  }
}
