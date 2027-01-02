import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart';
import '../../components/tied_knot.dart' show secondRibbon;
import '../../components/whole_words.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/confirm_sheet.dart' show showTiedSheet;
import 'solo_provider.dart';
import 'solo_range.dart' show severalSeasons;

/// Whether starting again leaves a viewing alone unfinished for good: the
/// person is asked first.
bool leavesUnfinished(SoloView solo) => solo.alone != null && !solo.finished;

/// Asks before [title] is started again before its end (#53). True to start
/// again, false to go on with the viewing, null when it is closed.
Future<bool?> askToStartAgain(
  BuildContext context, {
  required String title,
  required SoloView solo,
}) => showTiedSheet<bool>(context, _StartAgainSheet(title: title, solo: solo));

class _StartAgainSheet extends StatelessWidget {
  const _StartAgainSheet({required this.title, required this.solo});

  final String title;
  final SoloView solo;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final next = solo.episodes[solo.next];
    final number = next.number ?? next.ordinal;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: SizedBox(
              height: 112,
              child: CustomPaint(
                painter: _StoppedPainter(
                  ground: palette.accent,
                  ribbon: palette.onAccent,
                  stopped: secondRibbon(context),
                ),
              ),
            ),
          ),
          Padding(
            padding:
                const EdgeInsets.all(TiedSpacing.xl) +
                EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: TiedSpacing.md,
              children: [
                WholeWords.title(
                  labels.startAgainAsk(title),
                  style: theme.textTheme.headlineLarge!,
                ),
                Text(
                  labels.startAgainStays(
                    solo.alone!.number,
                    solo.counted.length,
                    solo.episodes.length,
                  ),
                  style: theme.textTheme.bodyLarge,
                ),
                Text(labels.startAgainEnds, style: theme.textTheme.bodyLarge),
                TiedFocusRing(
                  child: FilledButton(
                    key: const ValueKey('start-again-resume'),
                    autofocus: true,
                    style: bigButtonStyle(theme),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(
                      severalSeasons(solo.episodes)
                          ? labels.startAgainResumeOfSeason(
                              next.seasonNumber ?? 0,
                              number,
                            )
                          : labels.startAgainResume(number),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                TiedFocusRing(
                  child: OutlinedButton(
                    key: const ValueKey('start-again-go'),
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(labels.startAgain),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The viewing that stops, and under it the one that starts.
class _StoppedPainter extends CustomPainter {
  const _StoppedPainter({
    required this.ground,
    required this.ribbon,
    required this.stopped,
  });

  final Color ground;
  final Color ribbon;
  final Color stopped;

  @override
  void paint(Canvas canvas, Size size) {
    final own = Paint()..color = ribbon;
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = ground)
      ..drawRect(const Rect.fromLTRB(0, 20, 150, 48), Paint()..color = stopped)
      ..drawRect(const Rect.fromLTRB(162, 12, 180, 56), own)
      ..drawRect(const Rect.fromLTRB(0, 68, 74, 96), own);
  }

  @override
  bool shouldRepaint(_StoppedPainter old) =>
      old.ground != ground || old.ribbon != ribbon || old.stopped != stopped;
}
