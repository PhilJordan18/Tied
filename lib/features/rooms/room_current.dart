import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/width_class.dart';
import '../../components/big_form.dart';
import '../../components/large_title.dart';
import '../../components/poster.dart';
import '../../data/playlist_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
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
    this.posterFile,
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

  /// `poster_path` of [current]; null shows its neutral tile (#204).
  final String? posterFile;

  /// Width of the poster on a phone, and from the rail layout on.
  static const _phone = Size(104, 156);
  static const _wide = Size(180, 270);

  /// The narrowest the page is on a large screen, margins included. Its layout
  /// measures its children, so the real width cannot be read here.
  static const _pane = WidthClass.expandedFrom / 2;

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
        : labels.resumePoint(resume);
    final media = MediaQuery.of(context);
    final textScale = media.textScaler.scale(1);
    final poster =
        WidthClass.of(media.size.width, textScale: textScale).usesRail
        ? _wide
        : _phone;
    // Beside the title, unless the words need the width (UI & Design, #204).
    final beside =
        current != null && textScale <= 1.3 && media.size.width >= 360;
    final column =
        math.min(media.size.width, _pane) -
        2 * TiedSpacing.xl -
        (beside ? poster.width + TiedSpacing.lg : 0);
    // Beside the poster the options sit by the title only, and the pill
    // under it takes the whole column (UI & Design, #204).
    final optionsBeside = beside && options;
    final named = MergeSemantics(
      child: TiedFocusRing(
        child: Focus(
          focusNode: focus,
          skipTraversal: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: TiedSpacing.md,
            children: [
              // As tall as the options, so their whole target and focus ring
              // stay inside, and the pill starts under them.
              Container(
                constraints: BoxConstraints(minHeight: optionsBeside ? 48 : 0),
                alignment: optionsBeside ? AlignmentDirectional.topStart : null,
                padding: EdgeInsets.only(right: optionsBeside ? 48 : 0),
                child: LargeTitle(
                  current == null
                      ? labels.currentNone
                      : finished
                      ? labels.currentFinished(title)
                      : title,
                  // What the margins, the options and the poster leave.
                  room: column - (options ? 48 : 0) - 2,
                  // Smaller before it wraps, but no word is cut.
                  floor: beside ? TiedTypeScale.screenTitle : null,
                ),
              ),
              if (stopping)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    labels.currentStopping,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: TiedTheme.of(context).palette.onSurfaceMuted,
                    ),
                  ),
                )
              else if (status != null)
                Semantics(
                  label: status,
                  excludeSemantics: true,
                  child: _ResumePill(status, room: beside ? column : null),
                ),
            ],
          ),
        ),
      ),
    );
    final optionsButton = TiedFocusRing(
      child: IconButton(
        key: const ValueKey('current-options'),
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        onPressed: onOptions,
        icon: Icon(
          Icons.more_horiz,
          semanticLabel: labels.playlistOptions(title),
        ),
      ),
    );
    final heading = optionsBeside
        ? Stack(
            children: [
              named,
              Positioned(top: 0, right: 0, child: optionsButton),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: named),
              if (options) optionsButton,
            ],
          );
    final actions = [
      if (confirm case final confirm? when state == TitleState.toWatch) confirm,
      if (next case final next?)
        TiedFocusRing(
          child: FilledButton(
            key: const ValueKey('current-start'),
            style: bigButtonStyle(theme, working: starting),
            onPressed: onStart,
            child: starting
                ? ButtonStatus(labels.currentStarting)
                : Text(labels.currentStart(next), textAlign: TextAlign.center),
          ),
        ),
    ];
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: TiedSpacing.md,
      children: [heading, ...actions],
    );
    if (current == null) return words;
    final image = Poster(
      file: posterFile,
      width: poster.width,
      height: poster.height,
      radius: TiedRadii.control,
      placeholder: _Tile(title, size: poster),
    );
    if (!beside) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: TiedSpacing.md,
        children: [image, words],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: TiedSpacing.lg,
      children: [
        image,
        Expanded(child: words),
      ],
    );
  }
}

/// The neutral tile of the lists, at the size of the poster it stands for.
class _Tile extends StatelessWidget {
  const _Tile(this.title, {required this.size});

  final String title;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.avatarFill,
        borderRadius: BorderRadius.circular(TiedRadii.control),
      ),
      child: Text(
        title.characters.take(1).toString().toUpperCase(),
        textScaler: TextScaler.noScaling,
        style: Theme.of(context).textTheme.displayMedium
            ?.copyWith(color: palette.onAvatar),
      ),
    );
  }
}

/// The resume point. Beside the poster, in a [room] that narrow screens
/// make short, its side space is smaller and its letters too, down to 18 px,
/// before it takes two lines (UI & Design, #204).
class _ResumePill extends StatelessWidget {
  const _ResumePill(this.label, {required this.room});

  final String label;
  final double? room;

  static const _side = TiedSpacing.md;
  static const _smallest = 18.0;

  @override
  Widget build(BuildContext context) {
    final room = this.room;
    if (room == null) return PreviewPill(label: label);
    final style = TiedTheme.of(context).pill;
    final scaler = MediaQuery.textScalerOf(context);
    final painter = TextPainter(
      text: TextSpan(text: label.toUpperCase(), style: style),
      textScaler: scaler,
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    final size = style.fontSize!;
    final fit = ((room - 2 * _side) / width).clamp(_smallest / size, 1.0);
    return PreviewPill(
      label: label,
      side: _side,
      textScaler: TextScaler.linear(scaler.scale(size) / size * fit),
    );
  }
}
