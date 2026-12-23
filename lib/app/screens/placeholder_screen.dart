import 'package:material_ui/material_ui.dart';

import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';

/// A page that only says where the person is, until its feature is built.
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({
    super.key,
    required this.title,
    required this.body,
    this.back,
    this.children = const [],
  });

  final String title;
  final String body;

  /// The back control of a page opened from another one.
  final Widget? back;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(TiedSpacing.lg),
      children: [
        if (back != null) ...[
          Align(alignment: Alignment.centerLeft, child: back),
          const SizedBox(height: TiedSpacing.sm),
        ],
        PageHeading(title: title),
        const SizedBox(height: TiedSpacing.xs),
        Text(
          body,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (children.isNotEmpty) const SizedBox(height: TiedSpacing.lg),
        ...children,
      ],
    );
  }
}

/// The title of a page: uppercase on screen, sentence case for a screen
/// reader, and exposed as a heading.
class PageHeading extends StatelessWidget {
  const PageHeading({super.key, required this.title, this.poster = false});

  final String title;

  /// Larger, for a page that says one thing.
  final bool poster;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Text(
        title.toUpperCase(),
        semanticsLabel: title,
        // Beyond this a word would be cut in two on a small phone.
        textScaler: poster
            ? MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5)
            : null,
        style: poster
            ? Theme.of(context).textTheme.displayMedium
            : Theme.of(context).textTheme.headlineLarge,
      ),
    );
  }
}

/// A back control that names where it leads: "‹ Profil".
class BackLink extends StatelessWidget {
  const BackLink({
    super.key,
    required this.label,
    required this.semanticsLabel,
    required this.onTap,
    this.color,
  });

  /// The colour of the text of the page when null.
  final Color? color;
  final String label;
  final String semanticsLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TiedFocusRing(
      color: color,
      child: TextButton(
        style: color == null
            ? null
            : TextButton.styleFrom(foregroundColor: color),
        onPressed: onTap,
        child: Text(
          label,
          semanticsLabel: semanticsLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

/// The main action of such a page.
class PageAction extends StatelessWidget {
  const PageAction({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: TiedSpacing.xs),
        child: TiedFocusRing(
          child: FilledButton(onPressed: onPressed, child: Text(label)),
        ),
      ),
    );
  }
}
