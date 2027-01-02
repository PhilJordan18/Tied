import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink, PageHeading;
import '../../components/poster.dart';
import '../../components/dashed_border.dart';
import '../../components/episode_strip.dart' show EpisodeMark;
import '../../components/state_views.dart';
import '../../data/catalog_repository.dart' show TitleKind;
import '../../data/repository_providers.dart';
import '../../data/work_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../my_list/my_list_button.dart';
import '../rewatch/rewatch_pin.dart';
import '../solo/solo_provider.dart';
import '../solo/solo_range.dart' show EpisodePlace, severalSeasons;
import 'propose_to_room.dart';
import 'work_provider.dart';

/// The page of a title (#34): one ribbon per work, one fold per season or
/// part. What Tied does not know is written as unknown, never left out.
class TitleScreen extends ConsumerStatefulWidget {
  const TitleScreen({
    super.key,
    required this.workId,
    required this.backLabel,
    required this.backSpoken,
    required this.onBack,
    required this.onWork,
    required this.onNewRoom,
    required this.onNameNeeded,
    required this.onSignIn,
    required this.onWatched,
  });

  final String workId;

  /// The page it was opened from, as shown and as said.
  final String backLabel;
  final String backSpoken;
  final VoidCallback onBack;

  /// A related work was chosen.
  final ValueChanged<String> onWork;

  /// Proposing it (#38) needs a room, and a display name.
  final VoidCallback onNewRoom;
  final VoidCallback onNameNeeded;
  final VoidCallback onSignIn;

  /// They watched it alone (#49), up to the episode they touched, if any.
  final ValueChanged<EpisodePlace?> onWatched;

  @override
  ConsumerState<TitleScreen> createState() => _TitleScreenState();
}

class _TitleScreenState extends ConsumerState<TitleScreen> {
  /// The pin keeps what it does when the layout changes.
  final _pin = GlobalKey();

  /// What went wrong with it (#25).
  String? _pinProblem;

  @override
  void initState() {
    super.initState();
    // An airing work is read again from the source in the background: the
    // stored one shows at once, and a failure changes nothing on screen.
    ref.read(titleImportRepositoryProvider).refresh(widget.workId).then((_) {
      if (!mounted) return;
      ref.invalidate(workProvider(widget.workId));
      if (ref.read(playlistShownProvider)) {
        ref.invalidate(soloProvider(widget.workId));
      }
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final work = ref.watch(workProvider(widget.workId));
    final back = BackLink(
      label: labels.shellBackLink(widget.backLabel),
      semanticsLabel: widget.backSpoken,
      color: TiedTheme.of(context).palette.onAccent,
      onTap: widget.onBack,
    );
    // A refresh keeps the page on screen until the new read arrives.
    final loaded = work.value;
    if (loaded != null) {
      final film = loaded.kind == TitleKind.film;
      // Nothing waits for it: the marks come when they come, or never.
      final view = ref.watch(playlistShownProvider)
          ? ref.watch(soloProvider(widget.workId)).value
          : null;
      final alone =
          ref.watch(playlistShownProvider) &&
              (film || loaded.numberedEpisodes > 0)
          ? (
              seen: {
                for (final e in view?.episodes ?? const <WorkEpisode>[])
                  if (view!.seen.all.contains(e.id))
                    (
                      season: e.seasonNumber ?? 0,
                      number: e.number ?? e.ordinal,
                    ),
              },
              several: view != null && severalSeasons(view.episodes),
              open: (EpisodePlace? at) {
                // The recording page starts from what was seen: not from a
                // read that failed here in silence.
                if (ref.read(soloProvider(widget.workId)).hasError) {
                  ref.invalidate(soloProvider(widget.workId));
                }
                widget.onWatched(at);
              },
            )
          : null;
      return _Page(
        work: loaded,
        back: back,
        propose: ProposeToRoom(
          workId: widget.workId,
          onNewRoom: widget.onNewRoom,
          onNameNeeded: widget.onNameNeeded,
          onSignIn: widget.onSignIn,
        ),
        alone: alone,
        pin: ref.watch(playlistShownProvider)
            ? ({required wide}) => RewatchPin(
                key: _pin,
                workId: widget.workId,
                color: wide
                    ? TiedTheme.of(context).palette.accent
                    : TiedTheme.of(context).palette.onAccent,
                wide: wide,
                onProblem: (problem) {
                  if (problem == _pinProblem) return;
                  setState(() => _pinProblem = problem);
                },
                onSignIn: widget.onSignIn,
              )
            : null,
        pinProblem: _pinProblem,
        onWork: widget.onWork,
        onSignIn: widget.onSignIn,
      );
    }
    return ListView(
      children: [
        ColoredBox(
          color: TiedTheme.of(context).palette.accent,
          child: Padding(
            padding: const EdgeInsets.all(TiedSpacing.sm),
            child: Align(alignment: Alignment.centerLeft, child: back),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(TiedSpacing.lg),
          child: AsyncStateView<Work>(
            value: work,
            onRetry: () => ref.invalidate(workProvider(widget.workId)),
            onSignIn: widget.onSignIn,
            leaveLabel: widget.backSpoken,
            onLeave: widget.onBack,
            errorTitle: labels.loadErrorTitle,
            builder: (_) => const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }
}

// The ribbon of the mock-ups validated on 2026-12-23, in the measures UI &
// Design gave: it enters from the header, runs through every fold, turns at
// alternate ends, and crosses the relations. It is decoration only: the
// folds stay whole buttons, and a screen reader hears none of it.

/// Thickness of the ribbon, and least height of a fold.
const double _band = 52;

/// Space between two folds, which the ribbon crosses at its turn.
const double _gap = 14;

/// Margin of the ribbon on both sides.
const double _edge = TiedSpacing.xl;

/// Radius of the outside of a turn, and of the black bar's end inside it.
const Radius _turn = Radius.circular(_band);
const Radius _barEnd = Radius.circular(7);

const double _tileWidth = 100;
const double _tileHeight = 150;
const double _tileMinFont = 14;

/// From this width the page shows two columns.
const double _twoColumns = 720;

enum _Side {
  left,
  right;

  _Side get other => this == left ? right : left;

  EdgeInsets inset(double value) => this == left
      ? EdgeInsets.only(left: value)
      : EdgeInsets.only(right: value);

  AlignmentGeometry get alignment =>
      this == left ? Alignment.centerLeft : Alignment.centerRight;
}

/// What the page shows of the person's own viewings (#49): the episodes seen,
/// by season and number, and the way to record more.
typedef _Alone = ({
  Set<EpisodePlace> seen,
  bool several,
  ValueChanged<EpisodePlace?> open,
});

class _Page extends StatelessWidget {
  const _Page({
    required this.work,
    required this.back,
    required this.propose,
    required this.alone,
    required this.pin,
    required this.pinProblem,
    required this.onWork,
    required this.onSignIn,
  });

  final Work work;
  final Widget back;
  final Widget propose;

  /// Null while the playlist is not shown, or without a known episode.
  final _Alone? alone;

  /// Null while the playlist is not shown.
  final Widget Function({required bool wide})? pin;
  final String? pinProblem;
  final ValueChanged<String> onWork;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Large text counts as a narrower window, as in the shell.
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final wide =
            constraints.maxWidth / (scale < 1 ? 1 : scale) >= _twoColumns;
        // Phone: the ribbon comes down on the right and turns into the first
        // fold. Wide: it leaves the tile on the left and enters straight.
        // Wide: the band behind the tile is drawn by the first fold, to its
        // left, so it keeps the fold's height when the fold opens.
        final leadWidth = constraints.maxWidth / 3;
        final lead = Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: ColoredBox(color: palette.background)),
            Positioned.fill(
              child: OverflowBox(
                minWidth: 0,
                minHeight: 0,
                maxHeight: _tileHeight,
                child: Center(child: _PosterTile(work: work)),
              ),
            ),
          ],
        );
        final (first, rest) = _ribbon(
          context,
          work: work,
          alone: alone,
          onWork: onWork,
          entry: wide ? _Side.left : _Side.right,
          entryTurns: !wide,
          lead: wide ? (widget: lead, width: leadWidth) : null,
        );
        final list = ListView(
          children: wide
              ? [
                  _Columns(
                    left: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        TiedSpacing.sm,
                        TiedSpacing.sm,
                        TiedSpacing.sm,
                        _tileHeight / 2,
                      ),
                      child: Align(alignment: Alignment.topLeft, child: back),
                    ),
                    right: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _Heading(work: work, strip: false)),
                        if (pin?.call(wide: true) case final pin?)
                          Padding(
                            padding: const EdgeInsets.only(right: _edge),
                            child: pin,
                          ),
                      ],
                    ),
                  ),
                  _Columns(
                    left: const SizedBox.shrink(),
                    right: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [first, ...rest],
                    ),
                  ),
                ]
              : [
                  _Header(back: back, pin: pin?.call(wide: false), work: work),
                  _Heading(work: work, strip: true),
                  first,
                  ...rest,
                ],
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: ColoredBox(color: palette.accent)),
                  const Spacer(flex: 2),
                ],
              ),
            // The keys keep what the button says when the layout changes.
            Column(
              key: const ValueKey('page'),
              children: [
                Expanded(child: list),
                // Under what scrolls, never over it.
                Row(
                  children: [
                    if (wide) const Spacer(),
                    Expanded(
                      key: const ValueKey('actions'),
                      flex: 2,
                      child: _Actions(
                        work: work,
                        wide: wide,
                        maxHeight: constraints.maxHeight * 0.6,
                        propose: propose,
                        alone: alone,
                        pinProblem: pinProblem,
                        onSignIn: onSignIn,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// One third, two thirds: the wide layout.
class _Columns extends StatelessWidget {
  const _Columns({required this.left, required this.right});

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

/// The accent header of a phone: the back control, the pin, and the ribbon
/// coming from the left edge behind the tile, then turning down on the right.
class _Header extends StatelessWidget {
  const _Header({required this.back, required this.pin, required this.work});

  final Widget back;
  final Widget? pin;
  final Work work;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    const top = TiedSpacing.lg;
    const bandTop = top + (_tileHeight - _band) / 2;
    final leave = Padding(
      padding: const EdgeInsets.all(TiedSpacing.sm),
      child: Align(alignment: Alignment.centerLeft, child: back),
    );
    final hanging = pin == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(right: TiedSpacing.lg),
            child: pin,
          );
    return ColoredBox(
      color: palette.accent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hanging == null)
            leave
          else if (largePin(context)) ...[
            Align(alignment: Alignment.centerRight, child: hanging),
            leave,
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: leave),
                hanging,
              ],
            ),
          SizedBox(
            height: _tileHeight + 2 * top,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: _edge,
                  top: bandTop,
                  height: _band,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.background,
                      borderRadius: const BorderRadius.only(topRight: _turn),
                    ),
                  ),
                ),
                Positioned(
                  right: _edge,
                  width: _band,
                  top: bandTop + _band,
                  bottom: 0,
                  child: ColoredBox(color: palette.background),
                ),
                Positioned(
                  top: top,
                  left: 0,
                  right: 0,
                  child: Center(child: _PosterTile(work: work)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The poster (#204), over a plain tile with the title on it, which stays
/// while it loads, when there is none and when it fails.
class _PosterTile extends StatelessWidget {
  const _PosterTile({required this.work});

  final Work work;

  @override
  Widget build(BuildContext context) {
    final language = Localizations.localeOf(context).languageCode;
    final name =
        work.titles.shown(language) ??
        AppLocalizations.of(context).titleUnknown;
    // A steady colour per work, dark enough for light text. Not hashCode:
    // Dart does not promise it is the same on the web and on a phone.
    final hue = (work.id.codeUnits.fold(0, (sum, c) => sum + c) % 360)
        .toDouble();
    // Written smaller until the longest word fits: never cut inside a word.
    final upper = name.toUpperCase();
    final style = Theme.of(context).textTheme.headlineSmall
        ?.copyWith(color: TiedTheme.of(context).palette.onSurface, height: 1);
    const room = _tileWidth - 2 * TiedSpacing.sm;
    final base = style?.fontSize ?? 24;
    var size = base;
    for (final word in upper.split(RegExp(r'\s+'))) {
      final painter = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      // Floored: a word exactly as wide as the room still wraps.
      final fits = (base * room / painter.width).floorToDouble();
      if (fits < size) size = fits;
      painter.dispose();
    }
    // Never below the minimum: a title written without spaces (Japanese) is
    // one long "word", and simply wraps where it must.
    if (size < _tileMinFont) size = _tileMinFont;
    return Poster(
      file: work.posterPath,
      width: _tileWidth,
      height: _tileHeight,
      radius: TiedRadii.control,
      placeholder: Container(
        padding: const EdgeInsets.all(TiedSpacing.sm),
        decoration: BoxDecoration(
          color: HSLColor.fromAHSL(1, hue, 0.45, 0.28).toColor(),
          borderRadius: BorderRadius.circular(TiedRadii.control),
        ),
        child: Text(
          upper,
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          textScaler: TextScaler.noScaling,
          style: style?.copyWith(fontSize: size),
        ),
      ),
    );
  }
}

/// The title, the original title and "Série · 2014". On a phone the ribbon
/// comes down on their right ([strip]), so they leave that place free.
class _Heading extends StatelessWidget {
  const _Heading({required this.work, required this.strip});

  final Work work;
  final bool strip;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final language = Localizations.localeOf(context).languageCode;
    final original = work.titles.original(language);
    final kind = work.kind == TitleKind.film
        ? labels.searchFilm
        : labels.searchSeries;
    final year = work.year;
    final text = Semantics(
      container: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          _edge,
          TiedSpacing.lg,
          strip ? TiedSpacing.lg : _edge,
          TiedSpacing.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeading(
              title: work.titles.shown(language) ?? labels.titleUnknown,
            ),
            if (original != null)
              Text(
                original,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: palette.onSurfaceMuted,
                ),
              ),
            Text(
              year == null ? kind : labels.searchRowLine(kind, '$year'),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
    if (!strip) return text;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: text),
          SizedBox(
            width: _band,
            child: ColoredBox(color: palette.accent),
          ),
          const SizedBox(width: _edge),
        ],
      ),
    );
  }
}

/// The folds, the relations the ribbon crosses, then what is not known: the
/// first fold apart, for the wide layout that lines it up with the tile.
(Widget, List<Widget>) _ribbon(
  BuildContext context, {
  required Work work,
  required _Alone? alone,
  required ValueChanged<String> onWork,
  required _Side entry,
  required bool entryTurns,
  _Lead? lead,
}) {
  final labels = AppLocalizations.of(context);
  final numbered = [
    for (final segment in work.segments)
      if (!segment.isSpecials) segment,
  ];
  final specials = work.segments.where((s) => s.isSpecials).firstOrNull;
  final relations = _ordered(work.relations);
  final count = work.kind == TitleKind.film ? 1 : numbered.length;
  // The turn after fold i: the first one on the far side from the entry.
  _Side turn(int i) => i.isEven ? entry.other : entry;
  _Side? turnAfter(int i) =>
      i < count - 1 || relations.isNotEmpty ? turn(i) : null;
  _Side? turnBefore(int i) => i > 0 ? turn(i - 1) : (entryTurns ? entry : null);

  Widget fold(int i) {
    final flush = i == 0 && !entryTurns;
    final lead_ = i == 0 ? lead : null;
    if (work.kind == TitleKind.film) {
      return _Band(
        label: labels.searchFilm,
        trailing: alone == null || alone.seen.isEmpty ? null : const _Seen(),
        top: turnAfter(0),
        bottom: turnBefore(0),
        flushLeft: flush,
        lead: lead_,
      );
    }
    final segment = numbered[i];
    return _Fold(
      segment: segment,
      alone: alone,
      first: _firstNumber(numbered, segment),
      top: turnAfter(i),
      bottom: turnBefore(i),
      flushLeft: flush,
      lead: lead_,
    );
  }

  final last = count - 1;
  final rest = <Widget>[
    for (var i = 1; i <= last; i++) ...[_Connector(side: turn(i - 1)), fold(i)],
    if (relations.isNotEmpty) ...[
      _Connector(side: turn(last)),
      for (final (j, relation) in relations.indexed) ...[
        if (j > 0) _Strip(side: turn(last), height: TiedSpacing.sm),
        _RelationCard(relation: relation, crossing: turn(last), onWork: onWork),
      ],
    ],
    Padding(
      padding: const EdgeInsets.fromLTRB(_edge, TiedSpacing.lg, _edge, _edge),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!work.relations.any(
            (r) => r.type == RelationType.sequel && r.fromThisWork,
          ))
            _Unknown(
              label: labels.titleRelationSequel,
              value: labels.titleSequelUnknown,
            ),
          if (work.kind != TitleKind.film) ...[
            const SizedBox(height: TiedSpacing.sm),
            _Unknown(
              label: labels.titleSpecials,
              value: specials == null || specials.episodeCount == 0
                  ? labels.titleSpecialsUnknown
                  : labels.titleSpecialsCount(specials.episodeCount),
            ),
          ],
        ],
      ),
    ),
  ];
  if (count > 0) return (fold(0), rest);
  // No numbered fold: the band behind the tile still needs a row of its own.
  return (
    lead == null
        ? const SizedBox.shrink()
        : _Leading(
            lead: lead,
            child: const SizedBox(height: _band),
          ),
    rest,
  );
}

/// What the wide layout draws to the left of the first fold: the band behind
/// the tile, [width] wide.
typedef _Lead = ({Widget widget, double width});

/// Numbers run on across the parts of a season (#31): part 2 of a season
/// starts after the episodes of part 1.
int _firstNumber(List<WorkSegment> segments, WorkSegment segment) =>
    1 +
    segments
        .takeWhile((s) => s != segment)
        .where((s) => s.seasonNumber == segment.seasonNumber)
        .fold(0, (sum, s) => sum + s.episodeCount);

/// One group per type, in the order of #31; within a type, what comes
/// before this work first.
List<WorkRelation> _ordered(List<WorkRelation> relations) => [
  for (final type in RelationType.values) ...[
    for (final r in relations)
      if (r.type == type && !r.fromThisWork) r,
    for (final r in relations)
      if (r.type == type && r.fromThisWork) r,
  ],
];

/// One fold of the ribbon. Only the outside of a turn is rounded: [top] on
/// the side of the turn below it, [bottom] on the side of the turn above.
class _Band extends StatelessWidget {
  const _Band({
    required this.label,
    this.trailing,
    this.top,
    this.bottom,
    this.flushLeft = false,
    this.lead,
  });

  final String label;
  final Widget? trailing;
  final _Side? top;
  final _Side? bottom;

  /// The wide layout's first fold starts at the edge of its column; its text
  /// still lines up with the other folds.
  final bool flushLeft;
  final _Lead? lead;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final theme = Theme.of(context);
    final band = Container(
      constraints: const BoxConstraints(minHeight: _band),
      margin: EdgeInsets.only(left: flushLeft ? 0 : _edge, right: _edge),
      alignment: Alignment.centerLeft,
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.accent,
        borderRadius: BorderRadius.only(
          topLeft: top == _Side.left ? _turn : Radius.zero,
          topRight: top == _Side.right ? _turn : Radius.zero,
          bottomLeft: bottom == _Side.left ? _turn : Radius.zero,
          bottomRight: bottom == _Side.right ? _turn : Radius.zero,
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        TiedSpacing.xl + (flushLeft ? _edge : 0),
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
    return lead == null ? band : _Leading(lead: lead, child: band);
  }
}

/// [child] with the wide layout's band behind the tile drawn to its left,
/// as tall as [child].
class _Leading extends StatelessWidget {
  const _Leading({required this.lead, required this.child});

  final _Lead lead;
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
class _Connector extends StatelessWidget {
  const _Connector({required this.side});

  final _Side side;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    // The ribbon's colour only on the turn's side, under the bar's rounded
    // end: painted under the whole bar, it shows as a thin line at
    // fractional widths.
    return Container(
      height: _gap,
      margin: const EdgeInsets.symmetric(horizontal: _edge),
      child: Stack(
        children: [
          Align(
            alignment: side.alignment,
            child: Container(width: _band + _barEnd.x, color: palette.accent),
          ),
          Padding(
            padding: side.inset(_band),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.background,
                borderRadius: side == _Side.left
                    ? const BorderRadius.horizontal(left: _barEnd)
                    : const BorderRadius.horizontal(right: _barEnd),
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
class _Strip extends StatelessWidget {
  const _Strip({required this.side, this.height, this.outlined = false});

  final _Side side;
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
        horizontal: outlined ? _edge - outline : _edge,
      ),
      alignment: side.alignment,
      child: Container(
        width: _band + (outlined ? 2 * outline : 0),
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

/// A season or a part: a button that opens on its episode numbers. Open, the
/// ribbon goes on beside them, on the side of its next turn.
class _Fold extends StatefulWidget {
  const _Fold({
    required this.segment,
    required this.alone,
    required this.first,
    this.top,
    this.bottom,
    this.flushLeft = false,
    this.lead,
  });

  final WorkSegment segment;
  final _Alone? alone;
  final int first;
  final _Side? top;
  final _Side? bottom;
  final bool flushLeft;
  final _Lead? lead;

  @override
  State<_Fold> createState() => _FoldState();
}

class _FoldState extends State<_Fold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final palette = TiedTheme.of(context).palette;
    final segment = widget.segment;
    final name = segment.partNumber == null
        ? labels.titleSeason(segment.seasonNumber)
        : labels.titleSeasonPart(segment.seasonNumber, segment.partNumber!);
    final count = segment.episodeCount;
    final last = widget.first + count - 1;
    final seen =
        widget.alone?.seen
            .where(
              (e) =>
                  e.season == segment.seasonNumber &&
                  e.number >= widget.first &&
                  e.number <= last,
            )
            .length ??
        0;
    final (range, spoken) = count == 0
        ? (labels.titleCountUnknown, labels.titleFoldUnknownSpoken(name))
        : seen > 0
        ? (
            labels.countOfTotal(seen, count),
            labels.soloFoldSpoken(name, seen, count),
          )
        : widget.first == last
        ? ('$last', labels.titleFoldSpokenOne(name, last))
        : (
            labels.titleRange(widget.first, last),
            labels.titleFoldSpoken(
              name,
              labels.episodeRangeSpoken(widget.first, last),
            ),
          );
    void toggle() => setState(() => _open = !_open);
    final rangeText = Text(
      range,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(fontWeight: FontWeight.w700, color: palette.onAccent),
    );
    final band = _Band(
      label: name,
      top: widget.top,
      bottom: widget.bottom,
      flushLeft: widget.flushLeft,
      lead: widget.lead,
      // A fold that opens says so by its chevron; one that cannot has none.
      trailing: count == 0
          ? rangeText
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                rangeText,
                Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  color: palette.onAccent,
                  applyTextScaling: true,
                ),
              ],
            ),
    );
    if (count == 0) {
      return Semantics(
        container: true,
        label: spoken,
        excludeSemantics: true,
        child: band,
      );
    }
    final next = widget.top;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TiedFocusRing(
          radius: _band / 2,
          child: Semantics(
            container: true,
            button: true,
            expanded: _open,
            label: spoken,
            // excludeSemantics drops the InkWell's own tap: give it back.
            onTap: toggle,
            excludeSemantics: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('fold-${segment.id}'),
                onTap: toggle,
                child: band,
              ),
            ),
          ),
        ),
        // Built only when open: a long season costs nothing while closed.
        if (_open)
          Stack(
            children: [
              if (next != null) Positioned.fill(child: _Strip(side: next)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: _edge)
                    .add(next == null ? EdgeInsets.zero : next.inset(_band)),
                child: _Numbers(
                  segment: segment,
                  spoken: spoken,
                  alone: widget.alone,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _Numbers extends ConsumerWidget {
  const _Numbers({
    required this.segment,
    required this.spoken,
    required this.alone,
  });

  final WorkSegment segment;

  /// The fold's own words: the numbers are read as its list.
  final String spoken;
  final _Alone? alone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final numbers = ref.watch(episodeNumbersProvider(segment));
    return Padding(
      padding: const EdgeInsets.all(TiedSpacing.md),
      child: numbers.when(
        skipLoadingOnRefresh: false,
        loading: () => const LoadingSkeleton.rows(count: 1),
        error: (error, _) => StateCard(
          title: labels.loadErrorTitle,
          message: failureText(labels, error),
          actionLabel: labels.loadErrorRetry,
          onAction: () => ref.invalidate(episodeNumbersProvider(segment)),
        ),
        data: (list) => Semantics(
          container: true,
          explicitChildNodes: true,
          label: spoken,
          child: Wrap(
            spacing: TiedSpacing.xs,
            runSpacing: TiedSpacing.xs,
            children: [
              for (final n in list)
                if ((alone, n) case (final alone?, final n?))
                  _Number(
                    place: (season: segment.seasonNumber, number: n),
                    alone: alone,
                  )
                else
                  SizedBox(
                    width: TiedSizes.episodeCell,
                    height: TiedSizes.episodeCell,
                    // Large text shrinks to the cell instead of spilling over.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        n?.toString() ?? labels.titleEpisodeNoNumber,
                        semanticsLabel: n == null
                            ? labels.titleEpisodeNumberUnknown
                            : labels.titleEpisode(n),
                        style: Theme.of(context).textTheme.bodyLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An episode of the person's own: seen or not, and the way to say up to where
/// they watched. Nothing is recorded here.
class _Number extends StatelessWidget {
  const _Number({required this.place, required this.alone});

  final EpisodePlace place;
  final _Alone alone;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final palette = TiedTheme.of(context).palette;
    final seen = alone.seen.contains(place);
    final name = alone.several
        ? labels.soloEpisodeOfSeason(place.number, place.season)
        : labels.titleEpisode(place.number);
    void open() => alone.open(place);
    return Semantics(
      container: true,
      button: true,
      label: seen ? labels.soloSeenSpoken(name) : name,
      hint: labels.soloNumberHint,
      onTap: open,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: TiedSizes.episodeCell,
        child: Material(
          color: seen ? palette.surface : palette.background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(TiedRadii.control),
            side: seen
                ? BorderSide.none
                : BorderSide(
                    color: palette.onSurfaceMuted,
                    width: TiedSizes.stateOutline,
                  ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('number-${place.season}-${place.number}'),
            // The button under the page does the same: hundreds of numbers
            // must not come before it for a keyboard.
            canRequestFocus: false,
            onTap: open,
            child: EpisodeMark(
              number: '${place.number}',
              seen: seen,
              color: seen ? palette.onSurfaceMuted : palette.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// On the band of a film they have seen.
class _Seen extends StatelessWidget {
  const _Seen();

  @override
  Widget build(BuildContext context) {
    final color = TiedTheme.of(context).palette.onAccent;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: TiedSpacing.xs,
      children: [
        Icon(Icons.check, size: 18, color: color, applyTextScaling: true),
        Text(
          AppLocalizations.of(context).soloSeen,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color),
        ),
      ],
    );
  }
}

/// The bar under the page: one action per row, side by side in a wide window.
class _Actions extends ConsumerStatefulWidget {
  const _Actions({
    required this.work,
    required this.wide,
    required this.maxHeight,
    required this.propose,
    required this.alone,
    required this.pinProblem,
    required this.onSignIn,
  });

  final Work work;
  final bool wide;

  /// They scroll from there: the seasons keep their room.
  final double maxHeight;
  final Widget propose;
  final _Alone? alone;

  /// What went wrong with the pin (#25), which is out of sight further down.
  final String? pinProblem;
  final VoidCallback onSignIn;

  @override
  ConsumerState<_Actions> createState() => _ActionsState();
}

class _ActionsState extends ConsumerState<_Actions> {
  /// The buttons keep the focus, and what they do, when the layout changes.
  final _list = GlobalKey();
  final _watched = GlobalKey();
  final _said = GlobalKey();

  /// What went wrong with the list (#21).
  String? _problem;

  void _say(String? problem) {
    if (problem == _problem) return;
    setState(() => _problem = problem);
    if (problem != null) _showSaid();
  }

  @override
  void didUpdateWidget(_Actions old) {
    super.didUpdateWidget(old);
    final problem = widget.pinProblem;
    if (problem != null && problem != old.pinProblem) _showSaid();
  }

  void _showSaid() {
    // It is above the buttons: in large text, maybe out of sight.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final said = _said.currentContext;
      if (said != null) Scrollable.ensureVisible(said).ignore();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(playlistShownProvider)) return const SizedBox.shrink();
    final wide = widget.wide;
    final watched = switch (widget.alone) {
      final alone? => TiedFocusRing(
        key: _watched,
        child: OutlinedButton(
          key: const ValueKey('watched-alone'),
          onPressed: () => alone.open(null),
          child: Text(
            AppLocalizations.of(context).soloWatched,
            textAlign: TextAlign.center,
          ),
        ),
      ),
      null => null,
    };
    final list = MyListButton(
      key: _list,
      work: widget.work,
      onProblem: _say,
      onSignIn: widget.onSignIn,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          TiedSpacing.xl,
          14,
          TiedSpacing.xl,
          18,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Side by side when the longest word fits in half.
            final pair =
                watched != null &&
                (constraints.maxWidth - _between) / 2 >=
                    MediaQuery.textScalerOf(context).scale(_half);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: _between,
              children: [
                if (widget.pinProblem != null || _problem != null)
                  Column(
                    key: _said,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, problem) in [
                        widget.pinProblem,
                        _problem,
                      ].indexed)
                        if (problem != null)
                          Semantics(
                            key: ValueKey('$i-$problem'),
                            container: true,
                            liveRegion: true,
                            child: Text(
                              problem,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                    ],
                  ),
                // The same widget in both layouts: it keeps what the button
                // says.
                Flex(
                  key: const ValueKey('propose'),
                  direction: wide ? Axis.horizontal : Axis.vertical,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: wide
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.stretch,
                  spacing: _between,
                  children: [
                    Flexible(
                      flex: wide ? 1 : 0,
                      fit: FlexFit.tight,
                      child: widget.propose,
                    ),
                    if (wide) ...[?watched, list],
                  ],
                ),
                if (!wide && pair)
                  Row(
                    spacing: _between,
                    children: [
                      Expanded(child: watched),
                      Expanded(child: list),
                    ],
                  )
                else if (!wide) ...[
                  ?watched,
                  list,
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  static const double _between = 10;

  /// Least width of half a row, at the usual text size: its longest word is
  /// "Enregistrement…".
  static const double _half = 144;
}

/// A verified relation: the type over the other work's name, opening it.
class _RelationCard extends StatelessWidget {
  const _RelationCard({
    required this.relation,
    required this.crossing,
    required this.onWork,
  });

  final WorkRelation relation;

  /// The side where the ribbon crosses it; the card runs out of the screen
  /// there.
  final _Side crossing;
  final ValueChanged<String> onWork;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final palette = TiedTheme.of(context).palette;
    final theme = Theme.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final forward = relation.fromThisWork;
    final type = switch (relation.type) {
      RelationType.sequel =>
        forward ? labels.titleRelationSequel : labels.titleRelationPrequel,
      RelationType.sideStory =>
        forward ? labels.titleRelationSideStory : labels.titleRelationMainStory,
      RelationType.recapFilm =>
        forward ? labels.titleRelationRecapFilm : labels.titleRelationRecapped,
      RelationType.alternativeVersion => labels.titleRelationAlternative,
      RelationType.spinOff =>
        forward ? labels.titleRelationSpinOff : labels.titleRelationOrigin,
    };
    final name = relation.titles.shown(language) ?? labels.titleUnknown;
    final card = TiedFocusRing(
      child: Semantics(
        container: true,
        button: true,
        label: '$type, $name',
        onTap: () => onWork(relation.workId),
        excludeSemantics: true,
        child: Material(
          color: palette.onSurfaceMuted,
          child: InkWell(
            key: ValueKey('relation-${relation.workId}'),
            onTap: () => onWork(relation.workId),
            child: Padding(
              padding: const EdgeInsets.all(TiedSpacing.lg)
                  .add(crossing.inset(_edge + _band)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    type,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.background,
                    ),
                  ),
                  Text(
                    name.toUpperCase(),
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: palette.background,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Stack(
      children: [
        Padding(
          padding: crossing.other.inset(_edge),
          child: SizedBox(width: double.infinity, child: card),
        ),
        Positioned.fill(
          child: IgnorePointer(child: _Strip(side: crossing, outlined: true)),
        ),
      ],
    );
  }
}

/// What Tied does not know, in the dashed shape of the unknown.
class _Unknown extends StatelessWidget {
  const _Unknown({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      child: MergeSemantics(
        child: DashedBorder(
          color: palette.onSurfaceMuted,
          radius: TiedRadii.control,
          child: Padding(
            padding: const EdgeInsets.all(TiedSpacing.lg),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: TiedSpacing.md,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: palette.onSurfaceMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
