import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/width_class.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';

/// Places the sign-in [form] next to what Tied does (#14).
///
/// With room for two panes, Tied is on the left and the form on the right.
/// Otherwise the form comes first and the example sits at the bottom of the
/// page, where the keyboard may cover it.
class SignInLayout extends StatelessWidget {
  const SignInLayout({super.key, required this.form});

  final Widget form;

  static const double formWidth = 480;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = WidthClass.of(constraints.maxWidth, textScale: textScale);
        if (!width.usesRail) {
          return _FillScroll(
            height: constraints.maxHeight,
            padding: const EdgeInsets.all(TiedSpacing.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: formWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _Wordmark(),
                    const SizedBox(height: TiedSpacing.xl * 2),
                    // A tall tablet: the form sits in the middle.
                    if (width == WidthClass.medium) const Spacer(),
                    form,
                    const Spacer(),
                    const SizedBox(height: TiedSpacing.xl * 2),
                    const _RoomExample(),
                  ],
                ),
              ),
            ),
          );
        }
        final pane = constraints.maxWidth / 2;
        final gutter = math.max(TiedSpacing.xl * 2, pane * 0.1);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ColoredBox(
                color: TiedTheme.of(context).palette.surface,
                child: _FillScroll(
                  height: constraints.maxHeight,
                  padding: EdgeInsets.symmetric(
                    horizontal: gutter,
                    vertical: TiedSpacing.xl * 2,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _Wordmark(),
                      const Spacer(),
                      const SizedBox(height: TiedSpacing.xl * 2),
                      _Promise(size: (pane * 0.145).clamp(56, 112)),
                      const SizedBox(height: TiedSpacing.xl * 2),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: const _RoomExample(),
                      ),
                      const Spacer(),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: _FillScroll(
                height: constraints.maxHeight,
                padding: const EdgeInsets.all(TiedSpacing.xl * 2),
                child: Center(
                  child: SizedBox(width: formWidth, child: form),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Fills [height] and scrolls when [child] needs more. Not a lazy list:
/// every control must exist for Tab to reach it, even below the fold.
class _FillScroll extends StatelessWidget {
  const _FillScroll({
    required this.height,
    required this.padding,
    required this.child,
  });

  final double height;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: padding,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: math.max(0, height - padding.vertical),
      ),
      child: IntrinsicHeight(child: child),
    ),
  );
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final name = AppLocalizations.of(context).appName;
    return Text(
      name.toUpperCase(),
      semanticsLabel: name,
      style: Theme.of(context).textTheme.headlineMedium,
    );
  }
}

class _Promise extends StatelessWidget {
  const _Promise({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final promise = AppLocalizations.of(context).authPromise;
    return Text(
      promise.toUpperCase(),
      semanticsLabel: promise,
      // Sized from the pane and never under 56: scaled again, a word would
      // be cut in two.
      textScaler: TextScaler.noScaling,
      style: TiedTheme.of(context).poster
          .copyWith(fontSize: size, letterSpacing: 0),
    );
  }
}

/// What a room looks like in Tied: three people, the episodes each has seen,
/// and the one they are all tied to next. The viewer missed 6 to 9.
class _RoomExample extends StatelessWidget {
  const _RoomExample();

  static const int _episodes = 9;
  static const double _gap = 6;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final tied = TiedTheme.of(context);
    // Tall enough for a name at the reader's text size.
    final row = math.max(
      TiedSpacing.xl + TiedSpacing.sm,
      MediaQuery.textScalerOf(context).scale(TiedTypeScale.body) * 1.4,
    );
    final people = [
      (labels.authExampleFirstFriend, _episodes),
      (labels.authExampleSecondFriend, _episodes),
      (labels.authExampleYou, 5),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A drawing: the two lines below say the same in words.
        ExcludeSemantics(
          // Episodes appear in order, once, when the page opens.
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: _episodes + 1),
            // iOS reports its setting as reduceMotion only.
            duration:
                MediaQuery.disableAnimationsOf(context) ||
                    MediaQuery.reduceMotionOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 1100),
            builder: (context, shown, _) => IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (index, (name, _)) in people.indexed) ...[
                        if (index > 0) const SizedBox(height: _gap),
                        SizedBox(
                          height: row,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: 1,
                            child: Text(name, style: text.bodyMedium),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(width: TiedSpacing.md),
                  Expanded(
                    child: Column(
                      children: [
                        for (final (index, (_, seen)) in people.indexed) ...[
                          if (index > 0) const SizedBox(height: _gap),
                          Row(
                            children: [
                              for (var i = 1; i <= _episodes; i++)
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: _gap),
                                    child: Opacity(
                                      opacity: (shown - i + 1).clamp(0, 1),
                                      child: _Episode(
                                        number: i,
                                        height: row,
                                        seen: i <= seen,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  Opacity(
                    opacity: (shown - _episodes).clamp(0, 1),
                    child: Container(
                      width: TiedSizes.button,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: tied.palette.accent,
                        borderRadius: BorderRadius.circular(TiedRadii.control),
                      ),
                      child: Text(
                        '${_episodes + 1}',
                        textScaler: TextScaler.noScaling,
                        style: tied.pill,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.lg),
        Text(labels.authExampleRoom(_episodes + 1), style: text.titleMedium),
        const SizedBox(height: TiedSpacing.xs),
        Text(
          labels.authExampleGap,
          style: text.bodyMedium?.copyWith(color: tied.palette.onSurfaceMuted),
        ),
      ],
    );
  }
}

class _Episode extends StatelessWidget {
  const _Episode({
    required this.number,
    required this.seen,
    required this.height,
  });

  final int number;
  final bool seen;
  final double height;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    return Container(
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: seen ? palette.onSurfaceMuted : null,
        border: seen
            ? null
            : Border.all(
                color: palette.onSurfaceMuted,
                width: TiedSizes.stateOutline,
              ),
        borderRadius: BorderRadius.circular(TiedSpacing.sm),
      ),
      child: Text(
        '$number',
        textScaler: TextScaler.noScaling,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: seen ? palette.background : palette.onSurface),
      ),
    );
  }
}
