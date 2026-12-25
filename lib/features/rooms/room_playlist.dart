import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart';
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../data/playlist_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import 'confirm_sheet.dart';
import 'room_link.dart' show onTop;
import 'room_provider.dart';

/// What the room has still to watch, in order, and the way to propose a title
/// (#38).
class RoomPlaylist extends ConsumerStatefulWidget {
  const RoomPlaylist({
    super.key,
    required this.roomId,
    required this.proposeFirst,
    required this.onPropose,
    required this.onSignIn,
  });

  final String roomId;

  /// Whether proposing is the main action of the page.
  final bool proposeFirst;
  final VoidCallback onPropose;
  final VoidCallback onSignIn;

  @override
  ConsumerState<RoomPlaylist> createState() => _RoomPlaylistState();
}

/// What the line under the list says, and what its button does.
typedef _Note = ({String text, String? action, VoidCallback? onAction});

class _RoomPlaylistState extends ConsumerState<RoomPlaylist> {
  final _heading = FocusNode(debugLabel: 'playlist');
  final _noteFocus = FocusNode(debugLabel: 'playlist-note');

  /// The entry being taken out, or null.
  String? _leaving;

  /// Proposing again, or reading the list again.
  bool _working = false;
  bool _busy = false;
  _Note? _note;

  @override
  void dispose() {
    _heading.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  AppLocalizations get _labels => AppLocalizations.of(context);

  List<PlaylistEntry>? get _entries =>
      ref.read(playlistProvider(widget.roomId)).value?.entries;

  String _title(PlaylistEntry entry) =>
      ref
          .read(playlistProvider(widget.roomId))
          .value
          ?.titles[entry.workId]
          ?.shown(Localizations.localeOf(context).languageCode) ??
      _labels.titleUnknown;

  Future<void> _options(PlaylistEntry entry) async {
    if (_busy) return;
    _busy = true;
    final title = _title(entry);
    final sure = await showTiedSheet<bool>(
      context,
      Builder(
        builder: (context) => ChoiceSheet(
          title: title,
          children: [
            TiedFocusRing(
              child: OutlinedButton(
                key: const ValueKey('playlist-withdraw'),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(
                  entry.mine
                      ? _labels.playlistWithdrawMine
                      : _labels.playlistWithdrawOther,
                ),
              ),
            ),
            TiedFocusRing(
              child: OutlinedButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(),
                child: Text(_labels.sheetClose),
              ),
            ),
          ],
        ),
      ),
    );
    _busy = false;
    if ((sure ?? false) && mounted) await _withdraw(entry, title);
  }

  Future<void> _withdraw(PlaylistEntry entry, String title) => _change(
    start: () => _leaving = entry.id,
    send: (playlists) => playlists.withdraw(widget.roomId, entry.id),
    after: (error) {
      if (error is PlaylistRefused) return _refused;
      // After a lost answer, the list tells whether it has left.
      final there = _entries?.any((e) => e.id == entry.id) ?? true;
      if (error != null && there) {
        return _failed(
          _labels.playlistNotWithdrawn,
          error,
          () => _withdraw(entry, title),
        );
      }
      return (
        text: _labels.playlistWithdrawn(title),
        action: entry.mine ? _labels.playlistPutBack : null,
        onAction: entry.mine ? () => _putBack(entry.workId, title) : null,
      );
    },
  );

  Future<void> _putBack(String workId, String title) {
    String? taken;
    return _change(
      start: () => _working = true,
      send: (playlists) async {
        try {
          await playlists.propose(widget.roomId, workId);
        } on PlaylistRefused catch (error) {
          if (error.refusal != PlaylistRefusal.alreadyProposed) rethrow;
          // Null when it has left again: then it can be sent again.
          taken = (await playlists.proposedIn(workId))[widget.roomId];
          if (taken == null) throw const DataFailure(FailureKind.unexpected);
        }
      },
      after: (error) {
        if (taken case final name?) {
          return (
            text: _labels.playlistAlreadyBy(name),
            action: null,
            onAction: null,
          );
        }
        if (error is PlaylistRefused) return _refused;
        final there =
            _entries?.any((e) => e.mine && e.workId == workId) ?? false;
        if (error != null && !there) {
          return _failed(
            _labels.playlistNotProposed,
            error,
            () => _putBack(workId, title),
          );
        }
        SemanticsService.sendAnnouncement(
          View.of(context),
          title,
          Directionality.of(context),
        ).ignore();
        return null;
      },
    );
  }

  _Note get _refused =>
      (text: _labels.playlistNotPossible, action: null, onAction: null);

  _Note _failed(String text, Object error, VoidCallback again) =>
      switch (failureAction(error)) {
        FailureAction.retry => (
          text: text,
          action: _labels.loadErrorRetry,
          onAction: again,
        ),
        FailureAction.signIn => (
          text: text,
          action: _labels.errorSignInAgain,
          onAction: widget.onSignIn,
        ),
        FailureAction.leave => (text: text, action: null, onAction: null),
      };

  /// Sends one change at a time, then reads the list again, also after a
  /// failure: the server may have taken the change all the same.
  Future<void> _change({
    required VoidCallback start,
    required Future<void> Function(PlaylistRepository playlists) send,
    required _Note? Function(Object? error) after,
  }) async {
    if (_busy) return;
    _busy = true;
    setState(start);
    final readAgain = ref.read(readPlaylistAgainProvider);
    Object? failure;
    try {
      await send(ref.read(playlistRepositoryProvider));
    } on Object catch (error) {
      failure = error;
    }
    readAgain(widget.roomId);
    if (!mounted) return;
    await _settled();
    if (!mounted) return;
    _busy = false;
    setState(() {
      _leaving = null;
      _working = false;
      _note = after(failure);
    });
    _focus();
  }

  Future<void> _settled() async {
    try {
      await ref.read(playlistProvider(widget.roomId).future);
    } on Object {
      // Said on the page.
    }
  }

  Future<void> _readAgain() async {
    if (_busy) return;
    _busy = true;
    setState(() => _working = true);
    ref.invalidate(playlistProvider(widget.roomId));
    await _settled();
    if (!mounted) return;
    _busy = false;
    setState(() => _working = false);
    _focus();
  }

  /// The button that was pressed is gone, or could not keep the focus.
  void _focus() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !onTop(context)) return;
    final failed = ref.read(playlistProvider(widget.roomId)).hasError;
    (_note != null || failed ? _noteFocus : _heading).requestFocus();
  });

  @override
  Widget build(BuildContext context) {
    final labels = _labels;
    final theme = Theme.of(context);
    final list = playlistProvider(widget.roomId);
    ref.listen(list, (_, now) {
      // The room may be closed to them: the page says it.
      if (now.error case DataFailure(kind: FailureKind.notFound)
          when !now.isLoading) {
        ref.invalidate(roomProvider(widget.roomId));
      }
    });
    final state = ref.watch(list);
    final entries = state.value?.entries;
    final note =
        _note ??
        (state.hasError
            ? _failed(labels.playlistLoadError, state.error!, _readAgain)
            : null);
    final propose = Text(labels.playlistPropose);
    const proposeKey = ValueKey('playlist-propose');
    return Padding(
      padding: const EdgeInsets.only(top: TiedSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TiedSpacing.md,
        children: [
          TiedFocusRing(
            child: Focus(
              focusNode: _heading,
              skipTraversal: true,
              child: Semantics(
                header: true,
                child: Text(
                  (entries?.isEmpty ?? false
                          ? labels.playlistEmpty
                          : labels.playlistTitle)
                      .toUpperCase(),
                  semanticsLabel: entries?.isEmpty ?? false
                      ? labels.playlistEmpty
                      : labels.playlistTitle,
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ),
          ),
          if (entries == null && !state.hasError) const LoadingSkeleton.rows(),
          if (entries != null && entries.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: TiedSpacing.sm,
              children: [
                for (final (index, entry) in entries.indexed)
                  _row(theme, index + 1, entry),
              ],
            ),
          if (note != null)
            _NoteCard(
              note: note,
              focus: _noteFocus,
              working: !_working
                  ? null
                  : _note == null
                  ? labels.loadingLabel
                  : labels.playlistSending,
            ),
          SizedBox(
            width: double.infinity,
            child: TiedFocusRing(
              child: widget.proposeFirst
                  ? FilledButton(
                      key: proposeKey,
                      style: bigButtonStyle(theme),
                      onPressed: widget.onPropose,
                      child: propose,
                    )
                  : OutlinedButton(
                      key: proposeKey,
                      onPressed: widget.onPropose,
                      child: propose,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(ThemeData theme, int rank, PlaylistEntry entry) {
    final palette = TiedTheme.of(context).palette;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: palette.onSurfaceMuted,
    );
    final title = _title(entry);
    return CustomPaint(
      key: ValueKey(entry.id),
      painter: _RibbonPainter(palette.surface),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            0,
            TiedSpacing.xs,
            TiedSpacing.xl,
            TiedSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: MergeSemantics(
                  child: Row(
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 22),
                        child: Text(
                          '$rank',
                          style: theme.textTheme.headlineMedium,
                        ),
                      ),
                      const SizedBox(width: TiedSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: theme.textTheme.titleMedium),
                            if (_leaving == entry.id)
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  _labels.playlistWithdrawing,
                                  style: muted,
                                ),
                              )
                            else
                              Text(
                                entry.mine
                                    ? _labels.playlistByYou
                                    : _labels.playlistBy(entry.proposerName),
                                style: muted,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (entry.canWithdraw)
                TiedFocusRing(
                  child: IconButton(
                    key: ValueKey('playlist-options-${entry.workId}'),
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    onPressed: _leaving == null && !_working
                        ? () => _options(entry)
                        : null,
                    icon: Icon(
                      Icons.more_horiz,
                      semanticLabel: _labels.playlistOptions(title),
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

/// One line and at most one button, which is not the main one of the page.
class _NoteCard extends StatelessWidget {
  const _NoteCard({
    required this.note,
    required this.focus,
    required this.working,
  });

  final _Note note;
  final FocusNode focus;

  /// What the button says while it works, or null.
  final String? working;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final text = Semantics(
      liveRegion: true,
      child: Text(note.text, style: theme.textTheme.titleMedium),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(
        TiedSpacing.lg,
        TiedSpacing.sm,
        TiedSpacing.sm,
        TiedSpacing.sm,
      ),
      constraints: const BoxConstraints(minHeight: 60),
      decoration: BoxDecoration(
        border: Border.all(
          color: palette.onSurfaceMuted,
          width: TiedSizes.stateOutline,
        ),
        borderRadius: BorderRadius.circular(TiedRadii.card),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: TiedSpacing.sm,
        runSpacing: TiedSpacing.sm,
        children: [
          note.action == null
              ? TiedFocusRing(
                  child: Focus(
                    focusNode: focus,
                    skipTraversal: true,
                    child: text,
                  ),
                )
              : text,
          if (note.action case final action?)
            TiedFocusRing(
              child: TextButton(
                key: const ValueKey('playlist-note-action'),
                focusNode: focus,
                style: TextButton.styleFrom(
                  backgroundColor: palette.onSurface,
                  foregroundColor: palette.background,
                ),
                onPressed: working == null ? note.onAction : null,
                child: working == null ? Text(action) : ButtonStatus(working!),
              ),
            ),
        ],
      ),
    );
  }
}

/// A ribbon that waits: it comes from the edge of the page, and its end is cut
/// to a point.
class _RibbonPainter extends CustomPainter {
  const _RibbonPainter(this.color);

  final Color color;

  /// Past any edge: the page cuts it.
  static const _far = 2000.0;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..moveTo(-_far, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width - 13, size.height / 2)
      ..lineTo(size.width, size.height)
      ..lineTo(-_far, size.height)
      ..close(),
    Paint()..color = color,
  );

  @override
  bool shouldRepaint(_RibbonPainter old) => color != old.color;
}
