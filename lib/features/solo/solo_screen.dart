import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink, PageHeading;
import '../../components/big_form.dart' show ButtonStatus;
import '../../components/episode_strip.dart';
import '../../components/state_views.dart';
import '../../components/tied_knot.dart';
import '../../data/catalog_repository.dart' show TitleKind;
import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/request_key.dart';
import '../../data/solo_repository.dart';
import '../../data/work_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../appearance/preview_widgets.dart' show PreviewPill;
import '../auth/sign_in_motion.dart' show SignInMotion;
import '../rewatch/rewatch_provider.dart';
import '../rooms/room_playlist.dart' show NoteBox;
import '../title/work_provider.dart';
import 'solo_provider.dart';
import 'solo_range.dart';
import 'start_again_card.dart';
import 'start_again_sheet.dart';

/// Records what someone watched alone (#49). Nobody else sees it, and no room
/// moves. With [again], it starts the title again as a new viewing (#53).
class SoloScreen extends ConsumerStatefulWidget {
  const SoloScreen({
    super.key,
    required this.workId,
    required this.onTitle,
    required this.onSignIn,
    this.onResume,
    this.at,
    this.again = false,
  }) : assert(!again || onResume != null);

  final String workId;

  /// Back to the page of the title, once done or without recording.
  final VoidCallback onTitle;
  final VoidCallback onSignIn;

  /// Goes on with the viewing under way instead of starting again.
  final VoidCallback? onResume;

  /// The episode touched on that page.
  final EpisodePlace? at;
  final bool again;

  @override
  ConsumerState<SoloScreen> createState() => _SoloScreenState();
}

class _SoloScreenState extends ConsumerState<SoloScreen> {
  /// As first read: a later read, once something was sent, must not move what
  /// is being chosen.
  ({Work work, SoloView solo})? _shown;

  /// Opened again from its address, maybe after an answer that was lost: the
  /// new viewing may exist already, so nothing is sent before they say so.
  Future<void> _ask(Work work, SoloView solo) async {
    if (!widget.again ||
        ref.read(startAgainAskedProvider).take(widget.workId) ||
        !leavesUnfinished(solo)) {
      return;
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final again = await askToStartAgain(
      context,
      title: _nameOf(context, work),
      solo: solo,
    );
    if (!mounted || (again ?? false)) return;
    again == null ? widget.onTitle() : widget.onResume!();
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final work = ref.watch(workProvider(widget.workId));
    final solo = ref.watch(soloProvider(widget.workId));
    if (_shown == null && !work.isLoading && !solo.isLoading) {
      if ((work, solo) case (
        AsyncData(value: final work),
        AsyncData(value: final solo),
      )) {
        _shown = (work: work, solo: solo);
        _ask(work, solo).ignore();
      }
    }
    if (_shown case final shown? when shown.solo.episodes.isNotEmpty) {
      return _Recording(
        work: shown.work,
        solo: shown.solo,
        at: widget.at,
        again: widget.again,
        onTitle: widget.onTitle,
        onSignIn: widget.onSignIn,
      );
    }
    final name = _nameOf(context, work.value);
    return SoloFrame(
      back: name,
      onBack: widget.onTitle,
      size: SoloPanel.asking,
      pose: ({required bool words}) => const KnotPose(vertical: 0),
      children: [
        if (_shown != null)
          PageHeading(title: labels.sessionNothingToConfirm)
        else
          AsyncStateView<Object>(
            value: work.hasError ? work : solo,
            onRetry: () => ref
              ..invalidate(workProvider(widget.workId))
              ..invalidate(soloProvider(widget.workId)),
            onSignIn: widget.onSignIn,
            leaveLabel: labels.soloBack(name),
            onLeave: widget.onTitle,
            errorTitle: widget.again && !work.hasError
                ? labels.viewingsUnavailable
                : labels.loadErrorTitle,
            builder: (_) => const LoadingSkeleton.rows(count: 1),
          ),
      ],
    );
  }
}

String _nameOf(BuildContext context, Work? work) =>
    work?.titles.shown(Localizations.localeOf(context).languageCode) ??
    AppLocalizations.of(context).titleUnknown;

enum _Phase { choosing, sending, failed, saved }

class _Recording extends ConsumerStatefulWidget {
  const _Recording({
    required this.work,
    required this.solo,
    required this.at,
    required this.again,
    required this.onTitle,
    required this.onSignIn,
  });

  final Work work;
  final SoloView solo;
  final EpisodePlace? at;
  final bool again;
  final VoidCallback onTitle;
  final VoidCallback onSignIn;

  @override
  ConsumerState<_Recording> createState() => _RecordingState();
}

class _RecordingState extends ConsumerState<_Recording>
    with TickerProviderStateMixin {
  late EpisodeRange _range = widget.again
      ? const EpisodeRange(0, 0)
      : EpisodeRange.start(widget.solo, at: widget.at);

  /// Starting again, the viewing this one follows: fixed when the page opens,
  /// so that sending again cannot open a third one. Null when there was none
  /// alone: the recording opens the first.
  late final _after = widget.again ? widget.solo.alone?.id : null;

  /// The number of the viewing that starts.
  late final _viewing = (widget.solo.viewings.firstOrNull?.number ?? 0) + 1;

  /// The season on screen: the range may be in another one.
  late int? _season = _episodes[_range.to].seasonNumber;
  var _phase = _Phase.choosing;
  DataFailure? _failure;
  SoloRecording? _saved;

  /// The same while the same choice is sent again. A recording alone only adds
  /// episodes, so another choice takes another key.
  String _key = newRequestKey();
  bool _sent = false;

  /// One for the main button, whatever it says: the focus stays on it.
  final _main = FocusNode();
  final _previous = FocusNode();
  final _following = FocusNode();
  final _scroll = ScrollController();
  late final _tie = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final _recoil = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  late final ProviderContainer _container = ProviderScope.containerOf(
    context,
    listen: false,
  );

  List<WorkEpisode> get _episodes => widget.solo.episodes;

  /// The marks follow the server, even once the choice is made: a recording
  /// whose answer was lost may be there.
  Set<String> _seen = const {};
  bool get _film => widget.work.kind == TitleKind.film;
  late final bool _several = severalSeasons(_episodes);
  late final List<int?> _seasons = [
    ...{for (final e in _episodes) e.seasonNumber},
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Taken while mounted, for [dispose].
    _container;
  }

  @override
  void dispose() {
    // An answer may have been lost: the page of the title asks again. Not
    // here: no provider may change while the tree is being finalised.
    if (_sent) Future.microtask(_readAgain);
    _main.dispose();
    _previous.dispose();
    _following.dispose();
    _scroll.dispose();
    _tie.dispose();
    _recoil.dispose();
    super.dispose();
  }

  void _readAgain() {
    try {
      _container.invalidate(soloProvider(widget.work.id));
    } on StateError {
      // The container went with the app.
    }
  }

  // Words ---------------------------------------------------------------------

  AppLocalizations get _labels => AppLocalizations.of(context);

  static int _number(WorkEpisode e) => e.number ?? e.ordinal;

  /// The range in words. [named] adds the seasons.
  String _words({required bool named}) {
    final a = _episodes[_range.from], b = _episodes[_range.to];
    String place(String numbers, WorkEpisode e) =>
        named && e.seasonNumber != null
        ? _labels.sessionOfSeason(numbers, e.seasonNumber!)
        : numbers;
    if (a.seasonNumber != b.seasonNumber) {
      return _labels.soloSpanOfSeasons(
        _number(a),
        a.seasonNumber ?? 0,
        _number(b),
        b.seasonNumber ?? 0,
      );
    }
    return place(
      _range.from == _range.to
          ? '${_number(a)}'
          : _labels.titleRange(_number(a), _number(b)),
      a,
    );
  }

  String _ribbon() {
    final a = _episodes[_range.from], b = _episodes[_range.to];
    return a.seasonNumber == b.seasonNumber
        ? _words(named: false)
        : _labels.soloSpan(
            _labels.soloShortPlace(a.seasonNumber ?? 0, _number(a)),
            _labels.soloShortPlace(b.seasonNumber ?? 0, _number(b)),
          );
  }

  /// One end, with its season when that is not the one on screen.
  String _end(int index) {
    final e = _episodes[index];
    return e.seasonNumber == _season
        ? '${_number(e)}'
        : _labels.sessionOfSeason('${_number(e)}', e.seasonNumber!);
  }

  void _say(String words) => SemanticsService.sendAnnouncement(
    View.of(context),
    words,
    Directionality.of(context),
  ).ignore();

  // Choosing ------------------------------------------------------------------

  void _pick(int index) {
    setState(() => _range = _range.pick(index));
    _say(_labels.soloRangeSpoken(_words(named: _several)));
  }

  /// Which end the next episode touched moves; its season comes on screen.
  void _choose({required bool start}) => setState(() {
    _range = _range.moving(start: start);
    _season = _episodes[start ? _range.from : _range.to].seasonNumber;
  });

  void _change() {
    setState(() {
      _phase = _Phase.choosing;
      _failure = null;
      _key = newRequestKey();
    });
    _readAgain();
    _main.requestFocus();
  }

  // Sending -------------------------------------------------------------------

  Future<void> _send() async {
    // A second tap while the first is under way sends nothing more.
    if (_phase == _Phase.sending) return;
    setState(() {
      _phase = _Phase.sending;
      _failure = null;
      _sent = true;
    });
    SoloRecording? saved;
    DataFailure? failure;
    try {
      saved = await ref
          .read(soloRepositoryProvider)
          .record(
            widget.work.id,
            episodeIds: {
              for (final e in _episodes.sublist(_range.from, _range.to + 1))
                e.id,
            },
            key: _key,
            after: _after,
          );
    } on DataFailure catch (error) {
      failure = error;
    }
    // Even without an answer it may be recorded, and even once the page is left.
    _readAgain();
    if (!mounted) return;
    setState(() {
      _phase = saved == null ? _Phase.failed : _Phase.saved;
      _saved = saved;
      _failure = failure;
    });
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (saved == null) {
      if (!still) _recoil.forward(from: 0).ignore();
      return;
    }
    // With large text the page was scrolled down to its button.
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (!still) _tie.forward(from: 0).ignore();
    _say(
      [
        _outcome(saved),
        _summary(saved),
        ?_next(saved),
      ].join(_labels.sessionSeparator),
    );
  }

  String _outcome(SoloRecording saved) =>
      saved.added.isEmpty ? _labels.soloAlready : _labels.soloSaved;

  /// Exactly what was added; when nothing was, what they chose.
  String _summary(SoloRecording saved) {
    final name = _nameOf(context, widget.work);
    if (_film) return name;
    final episodes = saved.added.isEmpty
        ? _episodes.sublist(_range.from, _range.to + 1)
        : [
            for (final e in _episodes)
              if (saved.added.contains(e.id)) e,
          ];
    return '$name ${_labels.episodesAdded(episodes, severalSeasons: _several)}';
  }

  /// The episode after what they watched alone, or null after the last one.
  String? _next(SoloRecording saved) {
    final at =
        _episodes.lastIndexWhere((e) => saved.covered.contains(e.id)) + 1;
    if (_film || at == 0 || at == _episodes.length) return null;
    final e = _episodes[at];
    return _several
        ? _labels.soloNextOfSeason(e.seasonNumber ?? 0, _number(e))
        : _labels.soloNext(_number(e));
  }

  // Building ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final solo = ref.watch(soloProvider(widget.work.id)).value ?? widget.solo;
    // Starting again, nothing is seen until the new viewing exists.
    _seen = widget.again && solo.alone?.id == _after ? const {} : solo.counted;
    // Read from now on, for the card once it is saved.
    if (widget.again) ref.watch(rewatchProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([_tie, _recoil]),
      builder: (context, _) {
        final saved = _saved;
        final word = _film ? null : _ribbon().toUpperCase();
        final t = _recoil.value, tie = _tie.value;
        return SoloFrame(
          back: _nameOf(context, widget.work),
          onBack: widget.onTitle,
          size: switch (_phase) {
            _Phase.saved => SoloPanel.saved,
            _Phase.failed => SoloPanel.failed,
            _ => SoloPanel.asking,
          },
          pose: ({required bool words}) => KnotPose(
            vertical: 0,
            word: words ? word : null,
            written: (word?.characters.length ?? 0).toDouble(),
            scale: 1 - 0.035 * math.sin(math.pi * tie),
            shift:
                22 * math.sin(t * 5 * math.pi) * math.pow(1 - t, 2).toDouble(),
            rings: [
              ...SignInMotion.ring((tie / 0.75).clamp(0, 1), width: 9),
              ...SignInMotion.ring(((tie - 0.25) / 0.75).clamp(0, 1), width: 9),
            ],
          ),
          scroll: _scroll,
          actions: _actions(context),
          children: saved == null ? _asking(context) : _done(context, saved),
        );
      },
    );
  }

  List<Object> _asking(BuildContext context) {
    final labels = _labels;
    final locked = _phase != _Phase.choosing;
    return [
      PageHeading(title: _nameOf(context, widget.work)),
      if (widget.again && (_film || _season == null))
        Text(
          labels.viewingNumber(_viewing),
          style: Theme.of(context).textTheme.titleMedium,
        ),
      if (_season case final season? when !_film)
        _SeasonLine(
          name: widget.again
              ? labels.viewingOfSeason(_viewing, season)
              : labels.titleSeason(season),
          previousNode: _previous,
          nextNode: _following,
          onPrevious: _several ? () => _step(-1) : null,
          onNext: _several ? () => _step(1) : null,
          atFirst: locked || season == _seasons.first,
          atLast: locked || season == _seasons.last,
        ),
      const OnlyYouTag(),
      if (!_film) ...[
        _Dimmed(
          when: locked,
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: labels.soloRange,
            child: Wrap(
              spacing: TiedSpacing.sm,
              runSpacing: TiedSpacing.sm,
              children: [
                _End(
                  key: const ValueKey('solo-from'),
                  label: labels.soloFrom(_end(_range.from)),
                  active: _range.movesStart,
                  onPressed: locked ? null : () => _choose(start: true),
                ),
                _End(
                  key: const ValueKey('solo-to'),
                  label: labels.soloTo(_end(_range.to)),
                  active: !_range.movesStart,
                  onPressed: locked ? null : () => _choose(start: false),
                ),
              ],
            ),
          ),
        ),
        _strip(locked: locked),
      ],
    ];
  }

  void _step(int by) {
    final at = _seasons.indexOf(_season) + by;
    if (at < 0 || at >= _seasons.length) return;
    final (used, other) = by < 0
        ? (_previous, _following)
        : (_following, _previous);
    final keyboard = used.hasFocus;
    setState(() => _season = _seasons[at]);
    // The arrow used is off at the last season: the focus stays in the pair.
    if (keyboard && (at == 0 || at == _seasons.length - 1)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) other.requestFocus();
      });
    }
  }

  _Wide _strip({required bool locked}) {
    final first = _episodes.indexWhere((e) => e.seasonNumber == _season);
    final count = _episodes.where((e) => e.seasonNumber == _season).length;
    final end = (_range.movesStart ? _range.from : _range.to) - first;
    final from = _range.from - first;
    return (edge) => _Dimmed(
      when: locked,
      child: EpisodeStrip(
        // Another season is another row.
        key: ValueKey(_season),
        label: _labels.soloStrip(_season ?? 0),
        count: count,
        number: (i) => _number(_episodes[first + i]),
        spoken: (i) {
          final e = _episodes[first + i];
          final name = _several && e.seasonNumber != null
              ? _labels.soloEpisodeOfSeason(_number(e), e.seasonNumber!)
              : _labels.titleEpisode(_number(e));
          return _seen.contains(e.id) ? _labels.soloSeenSpoken(name) : name;
        },
        seen: (i) => _seen.contains(_episodes[first + i].id),
        from: from,
        to: _range.to - first,
        start: from >= 0 && from < count && !_range.movesStart
            ? from
            : end >= 0 && end < count
            ? end
            : 0,
        edge: edge,
        onPick: locked ? null : (i) => _pick(first + i),
      ),
    );
  }

  List<Widget> _done(BuildContext context, SoloRecording saved) {
    final next = _next(saved);
    return [
      PageHeading(title: _outcome(saved), poster: true),
      Text(_summary(saved), style: Theme.of(context).textTheme.bodyLarge),
      const OnlyYouTag(),
      if (next != null)
        Semantics(
          label: next,
          excludeSemantics: true,
          child: PreviewPill(label: next),
        ),
      if (widget.again)
        KeepPinCard(
          workId: widget.work.id,
          title: _nameOf(context, widget.work),
          onSignIn: widget.onSignIn,
        ),
    ];
  }

  List<Widget> _actions(BuildContext context) {
    final labels = _labels;
    final failure = _failure;
    final failed = _phase == _Phase.failed && failure != null;
    final then = failed ? failureAction(failure) : null;
    // Sent as it is, a refused choice is refused again: only another one helps.
    final again = then != FailureAction.leave;
    final (String label, VoidCallback onPressed) = switch (_phase) {
      _Phase.saved => (labels.sessionDone, widget.onTitle),
      _Phase.failed when then == FailureAction.signIn => (
        labels.errorSignInAgain,
        widget.onSignIn,
      ),
      _Phase.failed when again => (labels.sessionRetry, _send),
      _Phase.failed => (labels.sessionSkipChange, _change),
      _ when _film => (labels.soloConfirmFilm, _send),
      _ => (_confirmLabel(), _send),
    };
    return [
      if (failed)
        NoteBox(
          child: Semantics(
            liveRegion: true,
            child: Text(
              then == FailureAction.retry
                  ? labels.soloNotSaved
                  : [
                      labels.soloNotSaved,
                      failureText(labels, failure),
                    ].join(labels.sessionSeparator),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
      TiedFocusRing(
        key: const ValueKey('solo-main'),
        child: FilledButton(
          key: const ValueKey('solo-confirm'),
          focusNode: _main,
          // Still pressable while it sends, so that it keeps the focus.
          onPressed: onPressed,
          child: _phase == _Phase.sending
              ? ButtonStatus(labels.sessionSaving)
              : Text(label, textAlign: TextAlign.center),
        ),
      ),
      if (failed && again && !_film)
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('solo-change'),
            onPressed: _change,
            child: Text(labels.sessionSkipChange),
          ),
        ),
    ];
  }

  String _confirmLabel() {
    final a = _episodes[_range.from], b = _episodes[_range.to];
    // On screen, the season is written above: said again only when the choice
    // is not in it.
    final words = _words(
      named: a.seasonNumber != _season || b.seasonNumber != _season,
    );
    return _range.from == _range.to
        ? _labels.soloConfirmOne(words)
        : _labels.soloConfirmRange(words);
  }
}

enum SoloPanel { asking, failed, saved }

/// A part of the page that goes from one side to the other, and is told how
/// much to keep free at both ends.
typedef _Wide = Widget Function(double edge);

/// The ribbon of the title above what the page says, or on its left in a wide
/// window; the actions at the bottom.
class SoloFrame extends StatelessWidget {
  const SoloFrame({
    super.key,
    required this.back,
    this.backSpoken,
    required this.onBack,
    required this.size,
    required this.pose,
    this.marks,
    required this.children,
    this.actions = const [],
    this.scroll,
  });

  final String back;

  /// What a screen reader says of the way back, when not "Retour à [back]".
  final String? backSpoken;
  final VoidCallback onBack;
  final SoloPanel size;

  /// The ribbon, with [words] on it or without.
  final KnotPose Function({required bool words}) pose;

  /// Drawn over the ribbon, on the board of [TiedKnot] below [topInset].
  final CustomPainter Function(double topInset)? marks;

  /// Widgets, and [_Wide] ones.
  final List<Object> children;
  final List<Widget> actions;
  final ScrollController? scroll;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = math.max(
          1.0,
          MediaQuery.textScalerOf(context).scale(16) / 16,
        );
        final height = constraints.maxHeight;
        final wide = constraints.maxWidth / scale >= 720;
        final edge = wide
            ? (constraints.maxWidth / 16)
                  .clamp(TiedSpacing.xl, 80.0)
                  .roundToDouble()
            : TiedSpacing.xl;
        final (most, share) = switch (size) {
          _ when scale > 1.3 => (200.0, 0.25),
          SoloPanel.saved => (440.0, 0.52),
          SoloPanel.failed => (216.0, 0.28),
          SoloPanel.asking => (290.0, 0.36),
        };
        final panel = Stack(
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, panel) {
                  // The bottom of the text of the way back, and 4 more.
                  final link =
                      TiedSpacing.sm +
                      math.max(24, 0.75 * 16 * scale) +
                      0.7 * 16 * scale +
                      4;
                  // On a low panel the ribbon starts at 0.358 of its height:
                  // see the board of [TiedKnot].
                  const top = 590 / 900 - (590 - 352) / 800;
                  final inset = math.max(
                    0.0,
                    (link - top * panel.maxHeight) / (1 - top),
                  );
                  final unit = math.min(
                    panel.maxWidth / 720,
                    (panel.maxHeight - inset) / 800,
                  );
                  final knot = TiedKnot(
                    topInset: inset,
                    // Too small to be read, and the page says it.
                    pose: AlwaysStoppedAnimation(pose(words: 72 * unit >= 14)),
                  );
                  return switch (marks) {
                    final marks? => CustomPaint(
                      foregroundPainter: marks(inset),
                      child: knot,
                    ),
                    null => knot,
                  };
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(TiedSpacing.sm),
              child: Align(
                alignment: Alignment.topLeft,
                child: BackLink(
                  label: labels.shellBackLink(back),
                  semanticsLabel: backSpoken ?? labels.soloBack(back),
                  color: TiedTheme.of(context).palette.onAccent,
                  onTap: onBack,
                ),
              ),
            ),
          ],
        );
        List<Widget> spaced(List<Object> all) => [
          for (final child in all)
            if (child is _Wide)
              child(edge)
            else
              Padding(
                // What comes above a button must not rebuild it.
                key: (child as Widget).key,
                padding: EdgeInsets.symmetric(horizontal: edge),
                child: child,
              ),
        ];
        final said = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: spaced(children),
        );
        final does = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: spaced(actions),
        );
        final body = LayoutBuilder(
          builder: (context, room) => SingleChildScrollView(
            controller: scroll,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: room.maxHeight),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: TiedSpacing.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: wide
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.spaceBetween,
                  children: [
                    said,
                    Padding(
                      padding: const EdgeInsets.only(top: TiedSpacing.xl),
                      child: does,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        // The same tree on both sides: a turned phone keeps the choice.
        return Flex(
          direction: wide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedContainer(
              duration: still || wide
                  ? Duration.zero
                  : const Duration(milliseconds: 800),
              curve: Curves.easeOutExpo,
              width: wide ? constraints.maxWidth / 2 : constraints.maxWidth,
              height: wide ? height : math.min(most, height * share),
              child: panel,
            ),
            Expanded(child: body),
          ],
        );
      },
    );
  }
}

/// The season on screen, between the ways to the others.
class _SeasonLine extends StatelessWidget {
  const _SeasonLine({
    required this.name,
    required this.previousNode,
    required this.nextNode,
    required this.onPrevious,
    required this.onNext,
    required this.atFirst,
    required this.atLast,
  });

  final String name;
  final FocusNode previousNode;
  final FocusNode nextNode;

  /// Null for a title of one season.
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final bool atFirst;
  final bool atLast;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final words = Semantics(
      liveRegion: onNext != null,
      child: Text(name, style: Theme.of(context).textTheme.titleMedium),
    );
    if (onNext == null) return words;
    Widget arrow(
      String id,
      FocusNode node,
      String label,
      IconData icon,
      VoidCallback? onTap,
    ) => TiedFocusRing(
      child: IconButton(
        key: ValueKey(id),
        focusNode: node,
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        onPressed: onTap,
        icon: Icon(icon, semanticLabel: label),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: words),
        const SizedBox(width: TiedSpacing.sm),
        arrow(
          'solo-previous',
          previousNode,
          labels.sessionPreviousSeason,
          Icons.chevron_left,
          atFirst ? null : onPrevious,
        ),
        arrow(
          'solo-next-season',
          nextNode,
          labels.sessionNextSeason,
          Icons.chevron_right,
          atLast ? null : onNext,
        ),
      ],
    );
  }
}

/// Nobody else sees it.
class OnlyYouTag extends StatelessWidget {
  const OnlyYouTag({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(
          color: palette.onSurfaceMuted,
          width: TiedSizes.stateOutline,
        ),
        borderRadius: BorderRadius.circular(TiedRadii.control),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: TiedSpacing.sm,
        children: [
          const Icon(Icons.lock, size: 16, applyTextScaling: true),
          Flexible(
            child: Text(
              AppLocalizations.of(context).soloOnlyYou,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ],
      ),
    );
  }
}

/// One end of the range, and whether the next episode touched moves it.
class _End extends StatelessWidget {
  const _End({
    super.key,
    required this.label,
    required this.active,
    required this.onPressed,
  });

  final String label;
  final bool active;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final ink = active ? palette.onAccent : palette.onSurface;
    return MergeSemantics(
      child: Semantics(
        selected: active,
        child: TiedFocusRing(
          radius: TiedSizes.button / 2,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: ink,
              disabledForegroundColor: ink,
              backgroundColor: active ? palette.accent : null,
              disabledBackgroundColor: active ? palette.accent : null,
              shape: const StadiumBorder(),
              side: BorderSide(
                color: active ? palette.accent : palette.onSurfaceMuted,
                width: TiedSizes.stateOutline,
              ),
            ),
            onPressed: onPressed,
            child: Text(label),
          ),
        ),
      ),
    );
  }
}

/// Nothing in it can be changed for now.
class _Dimmed extends StatelessWidget {
  const _Dimmed({required this.when, required this.child});

  final bool when;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Opacity(opacity: when ? 0.45 : 1, child: child);
}
