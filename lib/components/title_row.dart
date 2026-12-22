import 'package:material_ui/material_ui.dart';

import '../theme/tied_theme.dart';
import '../theme/tied_tokens.dart';

/// A title in a list: a neutral tile with the initial of the title standing
/// for the poster, the name, one line of detail and an optional tag, which
/// goes under the text when the text is large. Posters come with the catalog.
class TitleRow extends StatelessWidget {
  const TitleRow({super.key, required this.title, this.detail, this.trailing});

  final String title;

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
        ExcludeSemantics(
          child: Container(
            width: 38,
            height: 52,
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
