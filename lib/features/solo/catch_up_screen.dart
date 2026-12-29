import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/big_form.dart' show ButtonStatus;
import '../../components/dashed_border.dart';
import '../../components/state_views.dart';
import '../../components/tied_knot.dart';
import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/request_key.dart';
import '../../data/sessions_repository.dart';
import '../../data/work_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../appearance/preview_widgets.dart' show PreviewPill;
import '../rooms/room_playlist.dart' show NoteBox;
import '../rooms/room_provider.dart';
import '../title/work_provider.dart';
import 'catch_up_provider.dart';
import 'solo_provider.dart';
import 'solo_screen.dart' show OnlyYouTag, SoloFrame, SoloPanel;

/// Catching up, alone, what a room watched without the person (#24): only the
/// episodes of that gap can be chosen, and they are recorded against the
/// room's viewing [cycleId], the one the person opened.
class CatchUpScreen extends ConsumerStatefulWidget {
  const CatchUpScreen({
    super.key,
    required this.roomId,
    required this.cycleId,
    required this.backLabel,
    this.backSpoken,
    required this.onBack,
    required this.onSignIn,
  });

  final String roomId;
  final String cycleId;

  /// Where the way back leads: Home, or null for the room, named.
  final String? backLabel;

  /// What a screen reader says of it, from Home.
  final String? backSpoken;
  final VoidCallback onBack;
  final VoidCallback onSignIn;

  @override
  ConsumerState<CatchUpScreen> createState() => _CatchUpScreenState();
}

/// What the page shows, as first read: a later read must not move what is
/// being chosen.
typedef _Gap = ({
  CatchUp gap,
  List<WorkEpisode> episodes,
  String title,
  String room,
});

class _CatchUpScreenState extends ConsumerState<CatchUpScreen> {
  _Gap? _shown;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final all = ref.watch(catchUpsProvider);
    final gap = all.value
        ?.where((g) => g.cycleId == widget.cycleId && g.roomId == widget.roomId)
        .firstOrNull;
    final solo = gap == null ? null : ref.watch(soloProvider(gap.titleId));
    final work = gap == null ? null : ref.watch(workProvider(gap.titleId));
    final room = ref.watch(roomProvider(widget.roomId));
    if (_shown == null && gap != null) {
      if ((solo?.value, work?.value, room.value) case (
        final solo?,
        final work?,
        final room?,
      )) {
        _shown = (
          gap: gap,
          episodes: [
            for (final e in solo.episodes)
              if (gap.episodeIds.containsValue(e.id)) e,
          ],
          title:
              work.titles.shown(Localizations.localeOf(context).languageCode) ??
              labels.titleUnknown,
          room: room.room.name,
        );
      }
    }
    final back = widget.backLabel ?? room.value?.room.name ?? labels.shellRooms;
    if (_shown case final shown? when shown.episodes.isNotEmpty) {
      return _Choosing(
        shown: shown,
        backLabel: back,
        backSpoken: widget.backSpoken,
        onBack: widget.onBack,
        onSignIn: widget.onSignIn,
      );
    }
    final failed = <AsyncValue<Object?>>[
      all,
      ?solo,
      ?work,
      room,
    ].where((v) => v.hasError);
    final read = !all.isLoading && all.hasValue;
    return SoloFrame(
      back: back,
      backSpoken: widget.backSpoken,
      onBack: widget.onBack,
      size: SoloPanel.asking,
      pose: ({required bool words}) => const KnotPose(vertical: 0),
      children: [
        // Nothing left here: caught up, or the room started the title again.
        if (read && gap == null)
          PageHeading(title: labels.catchUpNothingHere)
        else
          AsyncStateView<Object?>(
            value: failed.isEmpty ? const AsyncLoading() : failed.first,
            onRetry: () => ref
              ..invalidate(catchUpsProvider)
              ..invalidate(roomProvider(widget.roomId)),
            onSignIn: widget.onSignIn,
            leaveLabel: widget.backSpoken ?? labels.soloBack(back),
            onLeave: widget.onBack,
            errorTitle: labels.loadErrorTitle,
            builder: (_) => const LoadingSkeleton.rows(count: 1),
          ),
      ],
      actions: [
        if (read && gap == null)
          TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('catch-up-done'),
              onPressed: widget.onBack,
              child: Text(labels.sessionDone),
            ),
          ),
      ],
    );
  }
}

enum _Phase { choosing, sending, failed, refused, saved }

class _Choosing extends ConsumerStatefulWidget {
  const _Choosing({
    required this.shown,
    required this.backLabel,
    required this.backSpoken,
    required this.onBack,
    required this.onSignIn,
  });

  final _Gap shown;
  final String backLabel;
  final String? backSpoken;
  final VoidCallback onBack;
  final VoidCallback onSignIn;

  @override
  ConsumerState<_Choosing> createState() => _ChoosingState();
}

class _ChoosingState extends ConsumerState<_Choosing> {
  final Set<String> _on = {};
  var _phase = _Phase.choosing;
  DataFailure? _failure;

  /// The same while the same choice is sent again; another choice takes
  /// another key, or the server refuses it (QA condition 3).
  String _key = newRequestKey();

  /// What is left, read again from the server once saved; null when that read
  /// failed: then no number is shown (QA condition 1).
  Set<String>? _left;

  final _main = FocusNode();

  _Gap get _gap => widget.shown;
  List<WorkEpisode> get _episodes => _gap.episodes;
  AppLocalizations get _labels => AppLocalizations.of(context);

  late final List<int?> _seasons = [
    ...{for (final e in _episodes) e.seasonNumber},
  ];
  bool get _oneSeason => _seasons.length == 1;

  @override
  void dispose() {
    _main.dispose();
    super.dispose();
  }

  static int _number(WorkEpisode e) => e.number ?? e.ordinal;

  /// [episodes] in words: "6 à 9", "7 et 9", or with their seasons.
  String _words(Iterable<WorkEpisode> episodes, {bool spoken = false}) {
    final list = episodes.toList();
    if (_oneSeason) {
      final numbers = list.map(_number);
      return spoken
          ? _labels.episodeNumbersSpoken(numbers)
          : _labels.episodeNumbers(numbers);
    }
    // One part per season, so that ranges still read as ranges.
    final bySeason = <int, List<int>>{};
    for (final e in list) {
      (bySeason[e.seasonNumber ?? 0] ??= []).add(_number(e));
    }
    return [
      for (final MapEntry(key: season, value: numbers) in bySeason.entries)
        spoken
            ? _labels.catchUpSeasonSpoken(
                season,
                _labels.episodeNumbersSpoken(numbers),
              )
            : _labels.catchUpSeasonPart(
                season,
                _labels.episodeNumbers(numbers),
              ),
    ].join(_labels.catchUpSeasonsJoin);
  }

  List<WorkEpisode> get _picked => [
    for (final e in _episodes)
      if (_on.contains(e.id)) e,
  ];

  void _say(String words) => SemanticsService.sendAnnouncement(
    View.of(context),
    words,
    Directionality.of(context),
  ).ignore();

  void _toggle(Iterable<String> ids, {required bool on}) => setState(() {
    on ? _on.addAll(ids) : _on.removeAll(ids);
    _key = newRequestKey();
    if (_phase == _Phase.failed) {
      _phase = _Phase.choosing;
      _failure = null;
    }
  });

  Future<void> _send() async {
    if (_phase == _Phase.sending || _on.isEmpty) return;
    setState(() {
      _phase = _Phase.sending;
      _failure = null;
    });
    try {
      await ref
          .read(soloRepositoryProvider)
          .record(
            _gap.gap.titleId,
            episodeIds: {..._on},
            key: _key,
            catchUpCycleId: _gap.gap.cycleId,
          );
    } on DataFailure catch (failure) {
      // An answer lost may have been recorded: the list is read again.
      ref.invalidate(catchUpsProvider);
      if (!mounted) return;
      final refused =
          failure is SessionRefused ||
          failureAction(failure) == FailureAction.leave;
      setState(() {
        _phase = refused ? _Phase.refused : _Phase.failed;
        _failure = failure;
      });
      return;
    }
    // What is left comes from the server, never from what was sent.
    ref.invalidate(catchUpsProvider);
    Set<String>? left;
    try {
      final all = await ref.read(catchUpsProvider.future);
      final gap = all.where((g) => g.cycleId == _gap.gap.cycleId).firstOrNull;
      left = {...?gap?.episodeIds.values};
    } on DataFailure {
      left = null;
    }
    if (!mounted) return;
    setState(() {
      _phase = _Phase.saved;
      _left = left;
    });
    _say(
      [
        _headline(),
        _summary(spoken: true),
        ?_rest(spoken: true),
      ].join(_labels.sessionSeparator),
    );
  }

  String _headline() =>
      _left?.isEmpty ?? false ? _labels.catchUpUpToDate : _labels.soloSaved;

  String _summary({bool spoken = false}) => _labels.catchUpSummary(
    _gap.title,
    _words(_picked, spoken: spoken),
    _gap.room,
  );

  String? _rest({bool spoken = false}) {
    final left = _left;
    if (left == null || left.isEmpty) return null;
    return _labels.catchUpLeft(
      _words([
        for (final e in _episodes)
          if (left.contains(e.id)) e,
      ], spoken: spoken),
    );
  }

  String _refusal(DataFailure failure) => switch (failure) {
    SessionRefused(refusal: SessionRefusal.cycleClosed) =>
      _labels.sessionCycleClosed,
    SessionRefused(refusal: SessionRefusal.archived) => _labels.sessionArchived,
    _ => failureText(_labels, failure),
  };

  @override
  Widget build(BuildContext context) {
    final picked = _picked;
    final word = picked.isEmpty ? null : _words(picked).toUpperCase();
    return SoloFrame(
      back: widget.backLabel,
      backSpoken: widget.backSpoken,
      onBack: widget.onBack,
      size: switch (_phase) {
        _Phase.saved => SoloPanel.saved,
        _Phase.failed || _Phase.refused => SoloPanel.failed,
        _ => SoloPanel.asking,
      },
      pose: ({required bool words}) => KnotPose(
        vertical: 0,
        word: words ? word : null,
        written: (word?.characters.length ?? 0).toDouble(),
      ),
      marks: (inset) => _Holes(
        missed: [for (final e in _episodes) _number(e)],
        open: [
          for (final e in _episodes)
            if (!_on.contains(e.id)) _number(e),
        ],
        color: Color.lerp(
          TiedTheme.of(context).palette.accent,
          TiedTheme.of(context).palette.onAccent,
          0.16,
        )!,
        topInset: inset,
      ),
      actions: _actions(context),
      children: _phase == _Phase.saved ? _done(context) : _asking(context),
    );
  }

  List<Widget> _asking(BuildContext context) {
    final labels = _labels;
    final theme = Theme.of(context);
    final locked = _phase == _Phase.sending || _phase == _Phase.refused;
    final all = _on.length == _episodes.length;
    return [
      PageHeading(title: _gap.title),
      Text(
        _oneSeason && _seasons.single != null
            ? labels.catchUpWhere(_seasons.single!, _gap.room)
            : _gap.room,
        style: theme.textTheme.titleMedium,
      ),
      const OnlyYouTag(),
      Semantics(
        header: true,
        child: Text(
          labels.catchUpAsk.toUpperCase(),
          semanticsLabel: labels.catchUpAsk,
          style: theme.textTheme.titleLarge,
        ),
      ),
      Semantics(
        container: true,
        explicitChildNodes: true,
        child: Wrap(
          spacing: TiedSpacing.sm,
          runSpacing: TiedSpacing.sm,
          children: [
            for (final e in _episodes)
              _Cell(
                key: ValueKey('catch-up-${_number(e)}-${e.seasonNumber}'),
                label: _oneSeason
                    ? '${_number(e)}'
                    : labels.soloShortPlace(e.seasonNumber ?? 0, _number(e)),
                spoken: _oneSeason || e.seasonNumber == null
                    ? labels.titleEpisode(_number(e))
                    : labels.soloEpisodeOfSeason(_number(e), e.seasonNumber!),
                on: _on.contains(e.id),
                onPressed: locked
                    ? null
                    : () => _toggle([e.id], on: !_on.contains(e.id)),
              ),
            if (_episodes.length > 2)
              _Cell(
                key: const ValueKey('catch-up-all'),
                label: labels.catchUpAll,
                spoken: labels.catchUpAll,
                on: all,
                onPressed: locked
                    ? null
                    : () =>
                          _toggle([for (final e in _episodes) e.id], on: !all),
              ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _done(BuildContext context) {
    final rest = _rest();
    return [
      PageHeading(title: _headline(), poster: true),
      Text(_summary(), style: Theme.of(context).textTheme.bodyLarge),
      const OnlyYouTag(),
      if (rest != null)
        Semantics(
          label: _rest(spoken: true),
          excludeSemantics: true,
          child: PreviewPill(label: rest),
        ),
    ];
  }

  List<Widget> _actions(BuildContext context) {
    final labels = _labels;
    final failure = _failure;
    final picked = _picked;
    final then = failure == null ? null : failureAction(failure);
    final (String label, VoidCallback? onPressed) = switch (_phase) {
      _Phase.saved || _Phase.refused => (labels.sessionDone, widget.onBack),
      _Phase.failed when then == FailureAction.signIn => (
        labels.errorSignInAgain,
        widget.onSignIn,
      ),
      _Phase.failed => (labels.sessionRetry, _send),
      _ when picked.isEmpty => (labels.catchUpPick, null),
      _ when picked.length == 1 => (
        labels.soloConfirmOne(_words(picked)),
        _send,
      ),
      _ => (labels.soloConfirmRange(_words(picked)), _send),
    };
    return [
      if (failure != null && _phase != _Phase.choosing)
        NoteBox(
          child: Semantics(
            liveRegion: true,
            child: Text(
              _phase == _Phase.refused
                  ? _refusal(failure)
                  : [
                      labels.soloNotSaved,
                      failureText(labels, failure),
                    ].join(labels.sessionSeparator),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
      TiedFocusRing(
        // A note above must not rebuild it: it keeps the focus.
        key: const ValueKey('catch-up-main'),
        child: FilledButton(
          key: const ValueKey('catch-up-confirm'),
          focusNode: _main,
          // Still pressable while it sends, so that it keeps the focus.
          onPressed: _phase == _Phase.sending ? () {} : onPressed,
          child: _phase == _Phase.sending
              ? ButtonStatus(labels.sessionSaving)
              : Text(
                  label,
                  textAlign: TextAlign.center,
                  semanticsLabel: switch (_phase) {
                    _Phase.choosing when picked.length == 1 =>
                      labels.soloConfirmOne(_words(picked, spoken: true)),
                    _Phase.choosing when picked.length > 1 =>
                      labels.soloConfirmRange(_words(picked, spoken: true)),
                    _ => null,
                  },
                ),
        ),
      ),
    ];
  }
}

/// One missed episode: dashed until chosen, then filled. Told by shape, not
/// colour alone.
class _Cell extends StatelessWidget {
  const _Cell({
    super.key,
    required this.label,
    required this.spoken,
    required this.on,
    required this.onPressed,
  });

  final String label;
  final String spoken;
  final bool on;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final text = Text(
      label,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(color: on ? palette.onAccent : palette.onSurface),
    );
    final face = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 52, minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: TiedSpacing.sm),
        child: Center(widthFactor: 1, child: text),
      ),
    );
    return Opacity(
      // Locked once the server refused: told by the note, and seen here.
      opacity: onPressed == null ? 0.45 : 1,
      child: MergeSemantics(
        child: Semantics(
          button: true,
          selected: on,
          enabled: onPressed != null,
          onTap: onPressed,
          label: spoken,
          excludeSemantics: true,
          child: TiedFocusRing(
            radius: TiedRadii.control,
            child: Material(
              type: on ? MaterialType.canvas : MaterialType.transparency,
              color: on ? palette.accent : null,
              borderRadius: BorderRadius.circular(TiedRadii.control),
              child: InkWell(
                borderRadius: BorderRadius.circular(TiedRadii.control),
                onTap: onPressed,
                child: on
                    ? face
                    : DashedBorder(
                        color: palette.onSurface,
                        radius: TiedRadii.control,
                        child: face,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One hole in the top of the ribbon per missed episode, as drawn: it fills
/// once the episode is chosen. Decoration: the cells say the same.
class _Holes extends CustomPainter {
  const _Holes({
    required this.missed,
    required this.open,
    required this.color,
    required this.topInset,
  });

  final List<int> missed;
  final List<int> open;
  final Color color;
  final double topInset;

  @override
  void paint(Canvas canvas, Size size) {
    // shortcut: only one season's numbers line up; with several seasons the
    // holes stay in order but their gaps follow the numbers, which is enough
    // for a decoration.
    if (missed.isEmpty || open.isEmpty) return;
    final height = size.height - topInset;
    if (height <= 0) return;
    final from = missed.reduce(math.min);
    final span = missed.reduce(math.max) - from + 1;
    final each = math.min(72.0, 420 / span);
    final at = 300 - each * span / 2;
    // The board of [TiedKnot]: its top ribbon runs along y = 400, 96 wide.
    canvas
      ..clipRect(Offset.zero & size)
      ..translate(size.width * 440 / 720, topInset + height * 590 / 900)
      ..scale(math.min(size.width / 720, height / 800))
      ..translate(-440, -590);
    final paint = Paint()..color = color;
    for (final n in open) {
      canvas.drawRect(
        Rect.fromLTWH(at + (n - from) * each, 352, each - 8, 96),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Holes old) =>
      old.color != color ||
      old.topInset != topInset ||
      old.missed.join() != missed.join() ||
      old.open.join() != open.join();
}
