import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/big_form.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart' show SignInLayout;

/// Asks before the link of a room is ended, or [replace]d by a new one. True
/// only when the person chose to go on.
Future<bool> askToEndLink(BuildContext context, {required bool replace}) async {
  final sure = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    sheetAnimationStyle:
        MediaQuery.disableAnimationsOf(context) ||
            MediaQuery.reduceMotionOf(context)
        ? AnimationStyle.noAnimation
        : null,
    useSafeArea: true,
    clipBehavior: Clip.antiAlias,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
    constraints: const BoxConstraints(maxWidth: 560),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(TiedRadii.hero)),
    ),
    builder: (context) => _LinkSheet(replace: replace),
  );
  return sure ?? false;
}

class _LinkSheet extends StatefulWidget {
  const _LinkSheet({required this.replace});

  final bool replace;

  @override
  State<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<_LinkSheet>
    with SingleTickerProviderStateMixin {
  /// The open place slides away; the ribbon of the members does not move.
  late final _away = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );

  @override
  void dispose() {
    _away.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_away.isAnimating) return;
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (!still) {
      try {
        await _away.forward().orCancel;
      } on TickerCanceled {
        return; // Closed meanwhile.
      }
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: SizedBox(
              height: 132,
              child: CustomPaint(
                painter: _LinkPainter(
                  _away,
                  ground: palette.accent,
                  ribbon: palette.onAccent,
                ),
              ),
            ),
          ),
          Padding(
            padding:
                const EdgeInsets.all(TiedSpacing.xl) +
                EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: SignInLayout.formWidth,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PageHeading(
                      title: widget.replace
                          ? labels.linkReplaceTitle
                          : labels.linkEndTitle,
                    ),
                    const SizedBox(height: TiedSpacing.md),
                    Text(
                      widget.replace
                          ? labels.linkReplaceBody
                          : labels.linkEndBody,
                      style: theme.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: TiedSpacing.xl),
                    TiedFocusRing(
                      child: FilledButton(
                        key: const ValueKey('link-keep'),
                        autofocus: true,
                        style: bigButtonStyle(theme),
                        onPressed: () => Navigator.of(context).pop(false),
                        child: Text(labels.linkKeep),
                      ),
                    ),
                    const SizedBox(height: TiedSpacing.md),
                    TiedFocusRing(
                      child: OutlinedButton(
                        key: const ValueKey('link-confirm'),
                        onPressed: _go,
                        child: Text(
                          widget.replace
                              ? labels.linkCreateNew
                              : labels.linkEndLong,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The ribbon of the room, and under it the open place of its link.
class _LinkPainter extends CustomPainter {
  _LinkPainter(this.away, {required this.ground, required this.ribbon})
    : super(repaint: away);

  final Animation<double> away;
  final Color ground;
  final Color ribbon;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = ground);
    final paint = Paint()
      ..strokeWidth = 40
      ..color = ribbon;
    canvas.drawLine(const Offset(0, 40), Offset(size.width, 40), paint);
    paint.color = ribbon.withValues(alpha: 0.3);
    final from = size.width * Curves.easeInCubic.transform(away.value);
    for (var x = from; x < size.width; x += 38) {
      canvas.drawLine(
        Offset(x, 92),
        Offset(math.min(x + 26, size.width), 92),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LinkPainter old) =>
      old.ground != ground || old.ribbon != ribbon;
}
