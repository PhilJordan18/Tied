import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/width_class.dart';
import '../../components/tied_knot.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';

/// Pulling the knot down: by which share of its height, then letting go.
typedef KnotPull = ({ValueChanged<double> onMove, VoidCallback onEnd});

/// Places a [form] next to Tied's knot (#14): on its right with room for two
/// panes, under it otherwise.
///
/// Fills its page, status bar included: the page must not add a SafeArea.
class SignInLayout extends StatelessWidget {
  const SignInLayout({
    super.key,
    required this.form,
    required this.knot,
    this.back,
    this.pull,
  });

  /// In the corner of the knot instead of the name of the app.
  final Widget? back;

  /// A second way to do what a button of the [form] does, never the only one.
  final KnotPull? pull;

  final Widget form;
  final ValueListenable<KnotPose> knot;

  static const double formWidth = 420;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final safe = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = WidthClass.of(
          constraints.maxWidth,
          textScale: textScale,
        ).usesRail;
        if (wide) {
          // The status bar spans both panes: it stays on the background.
          return Padding(
            padding: EdgeInsets.only(top: safe.top),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _Brand(
                    knot: knot,
                    back: back,
                    pull: pull,
                    left: math.max(TiedSpacing.xl * 2, safe.left),
                    top: TiedSpacing.xl * 2,
                  ),
                ),
                Expanded(
                  // A ribbon of the form comes from the edge of its pane.
                  child: ClipRect(
                    child: _FillScroll(
                      height: constraints.maxHeight - safe.top,
                      padding:
                          const EdgeInsets.all(TiedSpacing.xl) +
                          EdgeInsets.only(
                            right: safe.right,
                            bottom: safe.bottom,
                          ),
                      child: Center(
                        child: SizedBox(width: formWidth, child: form),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return _FillScroll(
          height: constraints.maxHeight,
          padding: EdgeInsets.zero,
          // For the `Expanded`. It measures the form at the width of its
          // parent, so the form must fill it: a `SizedBox` would not do.
          child: IntrinsicHeight(
            child: Column(
              children: [
                // Takes what the form leaves: it shrinks for the keyboard.
                Expanded(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      // Large words of the back link stay above the ribbon.
                      minHeight:
                          160 +
                          safe.top +
                          (back == null ? 0 : 32 * math.max(0, textScale - 1)),
                      minWidth: double.infinity,
                    ),
                    // Under the status bar, and light in every mode.
                    child: AnnotatedRegion<SystemUiOverlayStyle>(
                      value: SystemUiOverlayStyle.dark,
                      child: _Brand(
                        knot: knot,
                        back: back,
                        pull: pull,
                        left: math.max(TiedSpacing.xl, safe.left),
                        top: TiedSpacing.xl,
                        statusBar: safe.top,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding:
                      EdgeInsets.symmetric(
                        horizontal: math.max(
                          TiedSpacing.xl,
                          (constraints.maxWidth - safe.horizontal - formWidth) /
                              2,
                        ),
                        vertical: TiedSpacing.xl + TiedSpacing.sm,
                      ) +
                      EdgeInsets.fromLTRB(
                        safe.left,
                        0,
                        safe.right,
                        safe.bottom,
                      ),
                  child: SizedBox(width: double.infinity, child: form),
                ),
              ],
            ),
          ),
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
      child: child,
    ),
  );
}

/// The knot, with the name in its corner.
class _Brand extends StatelessWidget {
  const _Brand({
    required this.knot,
    required this.back,
    required this.pull,
    required this.left,
    required this.top,
    this.statusBar = 0,
  });

  final ValueListenable<KnotPose> knot;
  final Widget? back;
  final KnotPull? pull;
  final double left;
  final double top;

  /// Height of the status bar drawn over it.
  final double statusBar;

  @override
  Widget build(BuildContext context) {
    final name = AppLocalizations.of(context).appName;
    return Stack(
      children: [
        Positioned.fill(
          child: switch (pull) {
            null => TiedKnot(topInset: statusBar, pose: knot),
            final pull => _Pulled(
              pull: pull,
              child: TiedKnot(topInset: statusBar, pose: knot),
            ),
          },
        ),
        if (back case final back?)
          Positioned(
            left: left - TiedSpacing.md,
            top: TiedSpacing.lg + statusBar,
            right: TiedSpacing.lg,
            child: Align(alignment: Alignment.centerLeft, child: back),
          )
        else
          Padding(
            padding: EdgeInsets.only(left: left, top: top + statusBar),
            child: Text(
              name.toUpperCase(),
              semanticsLabel: name,
              // Part of the logo: it keeps its size, clear of the ribbons.
              textScaler: TextScaler.noScaling,
              style: Theme.of(context).textTheme.headlineMedium
                  ?.copyWith(color: TiedTheme.of(context).palette.onAccent),
            ),
          ),
      ],
    );
  }
}

class _Pulled extends StatelessWidget {
  const _Pulled({required this.pull, required this.child});

  final KnotPull pull;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.grab,
    child: RawGestureDetector(
      excludeFromSemantics: true,
      behavior: HitTestBehavior.opaque,
      gestures: {
        _PullRecognizer: GestureRecognizerFactoryWithHandlers<_PullRecognizer>(
          () => _PullRecognizer(
            () =>
                (Scrollable.maybeOf(context)?.position.maxScrollExtent ?? 0) >
                0,
          ),
          (recognizer) => recognizer
            ..onUpdate = (details) {
              pull.onMove(details.delta.dy / context.size!.height);
            }
            ..onEnd = ((_) => pull.onEnd())
            ..onCancel = pull.onEnd,
        ),
      },
      child: child,
    ),
  );
}

/// Leaves the gesture to a page that scrolls.
class _PullRecognizer extends VerticalDragGestureRecognizer {
  _PullRecognizer(this._scrolls)
    : super(
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.stylus,
        },
      );

  final bool Function() _scrolls;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      !_scrolls() && super.isPointerAllowed(event);
}
