import 'package:material_ui/material_ui.dart';

import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';

// The ribbon that runs from fold to fold, on the page of a title and in "Mes
// visionnages". It is decoration only: a screen reader hears none of it.

/// Thickness of the ribbon, and least height of a fold.
const double foldBand = 52;

/// Space between two folds, which the ribbon crosses at its turn.
const double foldGap = 14;

/// Margin of the ribbon on both sides.
const double foldEdge = TiedSpacing.xl;

/// Radius of the outside of a turn, and of the black bar's end inside it.
const Radius foldTurn = Radius.circular(foldBand);
const Radius foldBarEnd = Radius.circular(7);

/// From this width the page shows two columns.
const double foldColumns = 720;

enum FoldSide {
  left,
  right;

  FoldSide get other => this == left ? right : left;

  EdgeInsets inset(double value) => this == left
      ? EdgeInsets.only(left: value)
      : EdgeInsets.only(right: value);

  AlignmentGeometry get alignment =>
      this == left ? Alignment.centerLeft : Alignment.centerRight;
}

/// What the wide layout draws to the left of the first fold: the band behind
/// the tile, [width] wide.
typedef FoldLead = ({Widget widget, double width});

/// One fold of the ribbon. Only the outside of a turn is rounded: [top] on
/// the side of the turn below it, [bottom] on the side of the turn above.
class FoldBand extends StatelessWidget {
  const FoldBand({
    super.key,
    required this.label,
    this.trailing,
    this.top,
    this.bottom,
    this.flushLeft = false,
    this.lead,
  });

  final String label;
  final Widget? trailing;
  final FoldSide? top;
  final FoldSide? bottom;

  /// The wide layout's first fold starts at the edge of its column; its text
  /// still lines up with the other folds.
  final bool flushLeft;
  final FoldLead? lead;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final theme = Theme.of(context);
    final band = Container(
      constraints: const BoxConstraints(minHeight: foldBand),
      margin: EdgeInsets.only(left: flushLeft ? 0 : foldEdge, right: foldEdge),
      alignment: Alignment.centerLeft,
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.accent,
        borderRadius: BorderRadius.only(
          topLeft: top == FoldSide.left ? foldTurn : Radius.zero,
          topRight: top == FoldSide.right ? foldTurn : Radius.zero,
          bottomLeft: bottom == FoldSide.left ? foldTurn : Radius.zero,
          bottomRight: bottom == FoldSide.right ? foldTurn : Radius.zero,
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        TiedSpacing.xl + (flushLeft ? foldEdge : 0),
        TiedSpacing.sm,
        TiedSpacing.xl,
        TiedSpacing.sm,
      ),
      child: DefaultTextStyle.merge(
        style: theme.textTheme.bodyMedium?.copyWith(color: palette.onAccent),
        // The full width, so that the range goes to the right end.
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: TiedSpacing.md,
            children: [
              Text(
                label.toUpperCase(),
                semanticsLabel: label,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: palette.onAccent,
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
    final lead = this.lead;
    return lead == null ? band : FoldLeading(lead: lead, child: band);
  }
}

/// [child] with the wide layout's band behind the tile drawn to its left,
/// as tall as [child].
class FoldLeading extends StatelessWidget {
  const FoldLeading({super.key, required this.lead, required this.child});

  final FoldLead lead;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned(
        left: -lead.width,
        width: lead.width,
        top: 0,
        bottom: 0,
        child: ExcludeSemantics(child: lead.widget),
      ),
      child,
    ],
  );
}

/// The space between two folds: the ribbon on the side of the turn, a black
/// bar with a rounded end everywhere else.
class FoldConnector extends StatelessWidget {
  const FoldConnector({super.key, required this.side});

  final FoldSide side;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    // The ribbon's colour only on the turn's side, under the bar's rounded
    // end: painted under the whole bar, it shows as a thin line at
    // fractional widths.
    return Container(
      height: foldGap,
      margin: const EdgeInsets.symmetric(horizontal: foldEdge),
      child: Stack(
        children: [
          Align(
            alignment: side.alignment,
            child: Container(
              width: foldBand + foldBarEnd.x,
              color: palette.accent,
            ),
          ),
          Padding(
            padding: side.inset(foldBand),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.background,
                borderRadius: side == FoldSide.left
                    ? const BorderRadius.horizontal(left: foldBarEnd)
                    : const BorderRadius.horizontal(right: foldBarEnd),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ],
      ),
    );
  }
}

/// The ribbon going straight down on one [side].
class FoldStrip extends StatelessWidget {
  const FoldStrip({
    super.key,
    required this.side,
    this.height,
    this.outlined = false,
  });

  final FoldSide side;
  final double? height;

  /// Over a relation card: a margin of background around it, as drawn.
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    const outline = 6.0;
    return Container(
      height: height,
      margin: EdgeInsets.symmetric(
        horizontal: outlined ? foldEdge - outline : foldEdge,
      ),
      alignment: side.alignment,
      child: Container(
        width: foldBand + (outlined ? 2 * outline : 0),
        color: palette.background,
        padding: EdgeInsets.symmetric(horizontal: outlined ? outline : 0),
        child: ColoredBox(
          color: palette.accent,
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// One third, two thirds: the wide layout.
class FoldColumns extends StatelessWidget {
  const FoldColumns({super.key, required this.left, required this.right});

  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: left),
      Expanded(flex: 2, child: right),
    ],
  );
}
