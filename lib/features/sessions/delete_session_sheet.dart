import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/big_form.dart';
import '../../data/data_errors.dart';
import '../../data/deletions_repository.dart';
import '../../data/history_repository.dart';
import '../../data/playlist_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart' show SignInLayout;
import '../history/history_ribbon.dart' show BandWords;
import '../rooms/confirm_sheet.dart' show showTiedSheet;
import '../rooms/room_link.dart' show shortDay;
import '../rooms/room_playlist.dart' show NoteBox;
import 'session_cells.dart' show StruckLine;

/// What came of the sheet, when something did. Null: the session is kept.
enum DeletionOutcome {
  /// Deleted, now or by a call sent before.
  deleted,

  /// "Suppression non confirmée", then "Fermer": it may have gone through.
  unknown,

  /// Someone else deleted it meanwhile.
  gone,

  /// Someone corrected it meanwhile.
  changed,
  archived,
  cycleClosed,

  /// Closed to the person, or they may no longer delete it.
  notAllowed,
}

/// Asks before deleting [session] (#256): what changes for the room and for
/// each person, and that nothing brings it back. Speaks of the session as it
/// is saved, never of the ticks in progress on the page. [you] is the
/// person's admission, said "toi".
Future<DeletionOutcome?> askToDeleteSession(
  BuildContext context, {
  required PastSession session,
  required String title,
  required bool film,
  required String? you,
}) => showTiedSheet<DeletionOutcome>(
  context,
  _DeleteSheet(session: session, title: title, film: film, you: you),
  drag: false,
);

class _DeleteSheet extends ConsumerStatefulWidget {
  const _DeleteSheet({
    required this.session,
    required this.title,
    required this.film,
    required this.you,
  });

  final PastSession session;
  final String title;
  final bool film;
  final String? you;

  @override
  ConsumerState<_DeleteSheet> createState() => _DeleteSheetState();
}

class _DeleteSheetState extends ConsumerState<_DeleteSheet> {
  DeletionPreview? _preview;

  /// What each person has to catch up now, by admission: the preview only
  /// says what enters and leaves it.
  Map<String, Set<int>> _gaps = const {};
  bool _previewFailed = false;
  bool _deleting = false;
  bool _deleteFailed = false;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  void _close(DeletionOutcome? outcome) {
    if (mounted) Navigator.of(context).pop(outcome);
  }

  /// The refusals that end the sheet: the page says them.
  DeletionOutcome? _outcomeOf(Object failure) => switch (failure) {
    DeletionRefused(refusal: DeletionRefusal.changed) =>
      DeletionOutcome.changed,
    DeletionRefused(refusal: DeletionRefusal.archived) =>
      DeletionOutcome.archived,
    DeletionRefused(refusal: DeletionRefusal.cycleClosed) =>
      DeletionOutcome.cycleClosed,
    DeletionRefused(refusal: DeletionRefusal.deleted) => DeletionOutcome.gone,
    DataFailure(kind: FailureKind.notFound) => DeletionOutcome.notAllowed,
    _ => null,
  };

  Future<void> _ask() async {
    setState(() => _previewFailed = false);
    try {
      final session = widget.session;
      // The preview first: its refusals end the sheet.
      final preview = await ref
          .read(deletionsRepositoryProvider)
          .preview(sessionId: session.id, expectedRevision: session.revision);
      final progress = await ref
          .read(sessionsRepositoryProvider)
          .cycleProgress(session.cycleId);
      final episodes = await ref
          .read(workRepositoryProvider)
          .episodes(session.workId);
      final ordinal = {for (final e in episodes) e.id: e.ordinal};
      Set<int> ordinals(Iterable<String> ids) => {
        for (final id in ids) ?ordinal[id],
      };
      final seen = ordinals(progress.roomSeen);
      if (mounted) {
        setState(() {
          _preview = preview;
          _gaps = {
            for (final change in preview.people)
              change.membershipId: seen.difference(
                ordinals(progress.coveredBy[change.membershipId] ?? const {}),
              ),
          };
        });
      }
    } on Object catch (failure) {
      _failed(failure);
    }
  }

  void _failed(Object failure) {
    if (!mounted) return;
    if (_outcomeOf(failure) case final outcome?) return _close(outcome);
    setState(() => _previewFailed = true);
  }

  Future<void> _delete() async {
    // A second press sends nothing (QA condition 8).
    if (_deleting) return;
    setState(() {
      _deleting = true;
      _deleteFailed = false;
    });
    try {
      await ref
          .read(deletionsRepositoryProvider)
          .delete(
            sessionId: widget.session.id,
            expectedRevision: widget.session.revision,
          );
      _close(DeletionOutcome.deleted);
    } on Object catch (failure) {
      if (!mounted) return;
      if (_outcomeOf(failure) case final outcome?) return _close(outcome);
      setState(() {
        _deleting = false;
        _deleteFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final preview = _preview;
    final Widget status;
    final List<Widget> buttons;
    if (_deleteFailed) {
      status = _status(context, labels.deleteNotConfirmed);
      buttons = [
        _main(
          'delete-close',
          labels.sheetClose,
          () => _close(DeletionOutcome.unknown),
        ),
        _second('delete-retry', labels.loadErrorRetry, _delete),
      ];
    } else if (_previewFailed) {
      status = _status(context, labels.correctEffectsUnavailable);
      buttons = [
        _main('delete-keep', labels.deleteKeep, () => _close(null)),
        _second('delete-retry', labels.loadErrorRetry, _ask),
      ];
    } else if (preview == null) {
      status = Align(
        alignment: AlignmentDirectional.centerStart,
        child: ButtonStatus(labels.loadingLabel),
      );
      buttons = [_main('delete-keep', labels.deleteKeep, () => _close(null))];
    } else {
      // Said when it arrives, before anyone presses "Supprimer".
      status = Semantics(
        liveRegion: true,
        container: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TiedSpacing.md,
          children: [
            _roomLines(context, labels, preview),
            ..._people(context, labels, preview),
            Text(labels.deleteForGood, style: theme.textTheme.titleSmall),
          ],
        ),
      );
      buttons = [
        _main(
          'delete-keep',
          labels.deleteKeep,
          _deleting ? null : () => _close(null),
        ),
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('delete-confirm'),
            // Pressable while it deletes, so that it keeps the focus.
            onPressed: _delete,
            child: _deleting
                ? ButtonStatus(labels.deleteDeleting)
                : Text(labels.deleteConfirm),
          ),
        ),
      ];
    }
    return PopScope(
      // While it deletes, Android's back does not close it (condition 8).
      // Once not confirmed it may have gone through: any way out reads again.
      canPop: !_deleting && !_deleteFailed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _deleteFailed) _close(DeletionOutcome.unknown);
      },
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Beyond 1.5 the title beside the block would cut a word at 320 px.
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.5,
              child: _Head(
                session: widget.session,
                title: widget.title,
                film: widget.film,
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
                  child: DefaultTextStyle.merge(
                    style: theme.textTheme.bodyLarge,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Beyond 1.5, "SUPPRIMER" would be cut in two at 320 px.
                        MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.5,
                          child: PageHeading(title: labels.deleteTitle),
                        ),
                        const SizedBox(height: TiedSpacing.md),
                        status,
                        const SizedBox(height: TiedSpacing.xl),
                        for (final (i, button) in buttons.indexed) ...[
                          if (i > 0) const SizedBox(height: TiedSpacing.md),
                          button,
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _main(String key, String label, VoidCallback? onPressed) =>
      TiedFocusRing(
        child: FilledButton(
          key: ValueKey(key),
          autofocus: true,
          style: bigButtonStyle(Theme.of(context)),
          onPressed: onPressed,
          child: Text(label),
        ),
      );

  Widget _second(String key, String label, VoidCallback onPressed) =>
      TiedFocusRing(
        child: OutlinedButton(
          key: ValueKey(key),
          onPressed: onPressed,
          child: Text(label),
        ),
      );

  Widget _status(BuildContext context, String words) => NoteBox(
    child: Semantics(
      liveRegion: true,
      child: Text(words, style: Theme.of(context).textTheme.titleSmall),
    ),
  );

  /// What the room line says, as the server's table of titles has it.
  Widget _roomLines(
    BuildContext context,
    AppLocalizations labels,
    DeletionPreview preview,
  ) {
    final theme = Theme.of(context);
    final lines = <Widget>[];
    if (!preview.isCurrentTitle) {
      // The room watches something else: nothing reopens by itself.
      lines.add(Text(labels.deleteProposeAgain(widget.title)));
    } else {
      if (preview.wasOnlySession) {
        lines.add(Text(labels.deleteOnlySession));
      } else if (preview.stateBefore == TitleState.finished &&
          preview.stateAfter != TitleState.finished) {
        lines.add(Text(labels.deleteNoLongerFinished));
      }
      final before = preview.resumeBefore;
      final after = preview.resumeAfter;
      lines.add(
        after == null
            ? Text(labels.correctWillFinish)
            : after == before
            ? Text(labels.deleteResumesStill(after))
            : StruckLine(
                now: labels.correctResumes(after),
                before: before == null ? null : '$before',
              ),
      );
    }
    return DefaultTextStyle.merge(
      style: theme.textTheme.titleSmall,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: lines,
      ),
    );
  }

  /// One block per change, with the people it concerns: "Noah et toi".
  List<Widget> _people(
    BuildContext context,
    AppLocalizations labels,
    DeletionPreview preview,
  ) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final groups = <String, ({Widget line, List<String> names, bool you})>{};
    for (final change in preview.people) {
      final (key, line) = _lineOf(labels, change);
      final you = change.membershipId == widget.you;
      final group = groups[key];
      groups[key] = (
        line: line,
        names: [...?group?.names, if (!you) change.name],
        you: (group?.you ?? false) || you,
      );
    }
    return [
      for (final group in groups.values)
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _capital(
                  labels.listOf([
                    ...group.names,
                    if (group.you) labels.sessionYou,
                  ]),
                ),
                style: theme.textTheme.titleSmall,
              ),
              DefaultTextStyle.merge(
                style: theme.textTheme.bodyMedium!.copyWith(
                  color: palette.onSurfaceMuted,
                ),
                child: group.line,
              ),
            ],
          ),
        ),
    ];
  }

  /// The lines of one person, and a key that groups the same lines. An
  /// episode can leave their viewing and enter their catch-up at once: both
  /// are said.
  (String, Widget) _lineOf(AppLocalizations labels, DeletionChange change) {
    final lines = <(String, Widget)>[
      if (change.removed.isNotEmpty)
        _said(
          labels.deleteNoLongerSeen(
            change.removed.length,
            labels.episodeNumbers(change.removed),
          ),
          labels.deleteNoLongerSeen(
            change.removed.length,
            labels.episodeNumbersSpoken(change.removed),
          ),
        ),
      // What remains to catch up, with what it replaces struck through.
      if (change.entering.isNotEmpty || change.leaving.isNotEmpty)
        _catchUp(labels, change),
    ];
    return (
      lines.map((l) => l.$1).join('|'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final l in lines) l.$2],
      ),
    );
  }

  (String, Widget) _catchUp(AppLocalizations labels, DeletionChange change) {
    final before = _gaps[change.membershipId] ?? const <int>{};
    final after = {...before, ...change.entering}..removeAll(change.leaving);
    String now(String Function(Iterable<int>) format) => after.isEmpty
        ? labels.correctNothingLeft
        : labels.deleteToCatchUp(after.length, format(after));
    final struck = before.isEmpty ? null : labels.episodeNumbers(before);
    return (
      '${now(labels.episodeNumbers)} ${struck ?? ''}',
      StruckLine(
        now: now(labels.episodeNumbers),
        said: now(labels.episodeNumbersSpoken),
        before: struck,
        saidBefore: before.isEmpty ? null : labels.episodeNumbersSpoken(before),
      ),
    );
  }

  (String, Widget) _said(String words, String spoken) =>
      (words, Text(words, semanticsLabel: spoken));
}

/// The session's block on the ribbon, its title and day, on the white band.
class _Head extends StatelessWidget {
  const _Head({required this.session, required this.title, required this.film});

  final PastSession session;
  final String title;
  final bool film;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    const band = 92.0;
    return ColoredBox(
      color: palette.accent,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(
          start: TiedSpacing.lg,
          end: TiedSpacing.lg,
        ),
        child: MergeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: band,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      color: palette.onAccent,
                      constraints: const BoxConstraints(minHeight: 64),
                      padding: const EdgeInsets.fromLTRB(
                        TiedSpacing.xs,
                        TiedSpacing.lg,
                        TiedSpacing.xs,
                        TiedSpacing.sm,
                      ),
                      alignment: Alignment.center,
                      child: BandWords(
                        (film
                                ? labels.sessionFilm
                                : labels.episodeNumbersKept(session.episodes))
                            .toUpperCase(),
                        said: film
                            ? labels.sessionFilm
                            : labels
                                  .sessionEpisodes(
                                    session.episodes.length,
                                    labels.episodeNumbersSpoken(
                                      session.episodes,
                                    ),
                                  )
                                  .toLowerCase(),
                        style: theme.textTheme.headlineMedium!.copyWith(
                          color: palette.accent,
                          height: 1,
                        ),
                      ),
                    ),
                    // The ribbon goes on below the block.
                    ExcludeSemantics(
                      child: CustomPaint(
                        size: const Size(band, 44),
                        painter: _Tail(palette.onAccent),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: TiedSpacing.lg),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: TiedSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title.toUpperCase(),
                        semanticsLabel: title,
                        style: theme.textTheme.titleLarge!.copyWith(
                          color: palette.onAccent,
                        ),
                      ),
                      Text(
                        shortDay(context, session.confirmedAt),
                        style: theme.textTheme.bodyMedium!.copyWith(
                          color: palette.onAccent,
                        ),
                      ),
                    ],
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

/// The ribbon under the block, folded once.
class _Tail extends CustomPainter {
  const _Tail(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final w = size.width;
    final h = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.1, h * 0.35)
        ..lineTo(w, 0)
        ..lineTo(w, h * 0.55)
        ..lineTo(w * 0.1, h * 0.9)
        ..close(),
      paint,
    );
  }

  @override
  bool shouldRepaint(_Tail old) => old.color != color;
}

/// "toi" alone starts a line: "Toi".
String _capital(String words) =>
    words.isEmpty ? words : words[0].toUpperCase() + words.substring(1);
