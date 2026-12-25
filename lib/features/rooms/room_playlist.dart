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

/// What the line under the list says, and what its button does. [failed]: it
/// already says that something went wrong.
typedef _Note = ({
  String text,
  String? action,
  VoidCallback? onAction,
  bool failed,
});

/// Where the focus goes in a line: its button, or its text without one. Not one
/// node for both: a node keeps what its last widget made of it.
class _NoteFocus {
  final text = FocusNode(debugLabel: 'playlist-note');
  final button = FocusNode(debugLabel: 'playlist-note-action');

  FocusNode of(_Note note) => note.action == null ? text : button;

  void dispose() {
    text.dispose();
    button.dispose();
  }
}

class _RoomPlaylistState extends ConsumerState<RoomPlaylist> {
  final _heading = FocusNode(debugLabel: 'playlist');
  final _noteFocus = _NoteFocus();
  final _errorFocus = _NoteFocus();

  /// The entry being taken out, or null.
  String? _leaving;

  bool _puttingBack = false;
  bool _reading = false;
  bool _busy = false;
  _Note? _note;

  @override
  void dispose() {
    _heading.dispose();
    _noteFocus.dispose();
    _errorFocus.dispose();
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
        onAction: entry.mine ? () => _putBack(entry.workId) : null,
        failed: false,
      );
    },
  );

  Future<void> _putBack(String workId) {
    String? taken;
    return _change(
      start: () => _puttingBack = true,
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
            failed: false,
          );
        }
        if (error is PlaylistRefused) return _refused;
        final there =
            _entries?.any((e) => e.mine && e.workId == workId) ?? false;
        if (error != null && !there) {
          return _failed(
            _labels.playlistNotProposed,
            error,
            () => _putBack(workId),
          );
        }
        final room = ref.read(roomProvider(widget.roomId)).value?.room.name;
        if (room != null) {
          SemanticsService.sendAnnouncement(
            View.of(context),
            _labels.playlistProposedIn(room),
            Directionality.of(context),
          ).ignore();
        }
        return null;
      },
    );
  }

  _Note get _refused => (
    text: _labels.playlistNotPossible,
    action: null,
    onAction: null,
    failed: false,
  );

  _Note _failed(String text, Object error, VoidCallback again) =>
      switch (failureAction(error)) {
        FailureAction.retry => (
          text: text,
          action: _labels.loadErrorRetry,
          onAction: again,
          failed: true,
        ),
        FailureAction.signIn => (
          text: text,
          action: _labels.errorSignInAgain,
          onAction: widget.onSignIn,
          failed: true,
        ),
        FailureAction.leave => (
          text: text,
          action: null,
          onAction: null,
          failed: true,
        ),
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
      _puttingBack = false;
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
    setState(() => _reading = true);
    ref.invalidate(playlistProvider(widget.roomId));
    await _settled();
    if (!mounted) return;
    _busy = false;
    setState(() => _reading = false);
    _focus();
  }

  /// The button that was pressed is gone, or could not keep the focus.
  void _focus() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !onTop(context)) return;
    final node = switch ((_note, _loadError)) {
      (final note?, _) => _noteFocus.of(note),
      (_, final error?) => _errorFocus.of(error),
      _ => _heading,
    };
    node.requestFocus();
    // Under a long list, what happened may be off screen.
    if (node.context case final line?) {
      Scrollable.ensureVisible(line, alignment: 0.5).ignore();
    }
  });

  /// Said too when a change went through but the list on screen is the old one.
  _Note? get _loadError {
    final error = ref.read(playlistProvider(widget.roomId)).error;
    return error == null || (_note?.failed ?? false)
        ? null
        : _failed(_labels.playlistLoadError, error, _readAgain);
  }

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
    final idle = _leaving == null && !_puttingBack && !_reading;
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
          if (_note case final note?)
            _NoteCard(
              note: note,
              focus: _noteFocus,
              enabled: idle,
              working: _puttingBack ? labels.playlistSending : null,
            ),
          if (_loadError case final error?)
            _NoteCard(
              note: error,
              focus: _errorFocus,
              enabled: idle,
              working: _reading ? labels.loadingLabel : null,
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
                        constraints: BoxConstraints(
                          minWidth: MediaQuery.textScalerOf(context).scale(22),
                        ),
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
                    onPressed: _leaving == null && !_puttingBack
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
    required this.enabled,
    required this.working,
  });

  final _Note note;
  final _NoteFocus focus;
  final bool enabled;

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
    return NoteBox(
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: TiedSpacing.sm,
        runSpacing: TiedSpacing.sm,
        children: [
          note.action == null
              ? TiedFocusRing(
                  child: Focus(
                    focusNode: focus.text,
                    skipTraversal: true,
                    child: text,
                  ),
                )
              : text,
          if (note.action case final action?)
            TiedFocusRing(
              child: TextButton(
                key: const ValueKey('playlist-note-action'),
                focusNode: focus.button,
                style: TextButton.styleFrom(
                  backgroundColor: palette.onSurface,
                  foregroundColor: palette.background,
                  // The words are the news, unless another title is leaving.
                  disabledBackgroundColor: working == null
                      ? palette.background
                      : palette.onSurface,
                  disabledForegroundColor: working == null
                      ? palette.onSurfaceMuted
                      : palette.background,
                ),
                onPressed: enabled ? note.onAction : null,
                child: working == null ? Text(action) : ButtonStatus(working!),
              ),
            ),
        ],
      ),
    );
  }
}

/// The outline of a line that says what happened.
class NoteBox extends StatelessWidget {
  const NoteBox({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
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
      alignment: AlignmentDirectional.centerStart,
      child: child,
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
