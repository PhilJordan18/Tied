import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/width_class.dart';
import '../../components/big_form.dart';
import '../../data/playlist_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../appearance/preview_widgets.dart' show PreviewPill;

/// The title a room is watching, or the question when there is one to start
/// (#40).
class RoomCurrent extends StatelessWidget {
  const RoomCurrent({
    super.key,
    required this.current,
    required this.title,
    required this.next,
    required this.focus,
    required this.starting,
    required this.stopping,
    required this.onStart,
    required this.onOptions,
    this.confirm,
  });

  final CurrentTitle? current;

  /// The name of [current].
  final String title;

  /// The name of the title to start, or null when none is offered.
  final String? next;
  final FocusNode focus;
  final bool starting;
  final bool stopping;

  /// Null while something else is sent.
  final VoidCallback? onStart;
  final VoidCallback? onOptions;

  /// The way to confirm a session (#47), shown while the title is to watch.
  final Widget? confirm;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = current?.state;
    final finished = state == TitleState.finished;
    // A finished title leaves when the next one starts.
    final options = current != null && !finished;
    final resume = current?.resume ?? 1;
    final status = state == TitleState.upToDate
        ? labels.currentUpToDate
        // 1 also means that nothing was watched yet.
        : resume > 1
        ? labels.resumeEpisode(resume)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: TiedSpacing.md,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              // Around the focus: the heading itself is then the focused node.
              child: MergeSemantics(
                child: TiedFocusRing(
                  child: Focus(
                    focusNode: focus,
                    skipTraversal: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: TiedSpacing.md,
                      children: [
                        _Poster(
                          current == null
                              ? labels.currentNone
                              : finished
                              ? labels.currentFinished(title)
                              : title,
                          beside: 2 * TiedSpacing.xl + (options ? 48 : 0),
                        ),
                        if (stopping)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              labels.currentStopping,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: TiedTheme.of(context)
                                    .palette
                                    .onSurfaceMuted,
                              ),
                            ),
                          )
                        else if (status != null)
                          Semantics(
                            label: status,
                            excludeSemantics: true,
                            child: PreviewPill(label: status),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (options)
              TiedFocusRing(
                child: IconButton(
                  key: const ValueKey('current-options'),
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  onPressed: onOptions,
                  icon: Icon(
                    Icons.more_horiz,
                    semanticLabel: labels.playlistOptions(title),
                  ),
                ),
              ),
          ],
        ),
        if (confirm case final confirm? when state == TitleState.toWatch)
          confirm,
        if (next case final next?)
          TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('current-start'),
              style: bigButtonStyle(theme, working: starting),
              onPressed: onStart,
              child: starting
                  ? ButtonStatus(labels.currentStarting)
                  : Text(
                      labels.currentStart(next),
                      textAlign: TextAlign.center,
                    ),
            ),
          ),
      ],
    );
  }
}

/// The large title. The words are the names of films: one that is wider than
/// the page is made smaller rather than cut in two.
class _Poster extends StatelessWidget {
  const _Poster(this.title, {required this.beside});

  final String title;

  /// What the margins and the options take of the width.
  final double beside;

  /// The narrowest the page is on a large screen, margins included. Its layout
  /// measures its children, so the real width cannot be read here.
  static const _pane = WidthClass.expandedFrom / 2;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.displayMedium!;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5);
    final painter = TextPainter(
      text: TextSpan(text: title.toUpperCase(), style: style),
      textScaler: scaler,
      textDirection: Directionality.of(context),
    )..layout();
    final widest = painter.minIntrinsicWidth;
    painter.dispose();
    final room = math.min(MediaQuery.sizeOf(context).width, _pane) - beside - 2;
    final fit = math.min(1.0, room / widest);
    final size = style.fontSize!;
    return Semantics(
      header: true,
      child: Text(
        title.toUpperCase(),
        semanticsLabel: title,
        // The scaler leaves the space between the letters as it is.
        style: style.copyWith(letterSpacing: (style.letterSpacing ?? 0) * fit),
        textScaler: TextScaler.linear(scaler.scale(size) / size * fit),
      ),
    );
  }
}
