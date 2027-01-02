import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart';
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../components/poster.dart';
import '../../data/playlist_repository.dart';
import '../history/room_history_button.dart';
import '../solo/room_catch_up.dart';
import '../sessions/pending_session_widgets.dart';
import '../sessions/confirm_session_button.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import 'alternate_sheet.dart';
import 'alternation.dart';
import 'confirm_sheet.dart';
import 'room_current.dart';
import 'room_order.dart';
import 'room_link.dart' show onTop;
import 'room_provider.dart';
import 'shuffle.dart';

/// What the room watches now (#40), then what it has still to watch, in order,
/// and the way to propose a title (#38).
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

/// What a person can do with a title.
enum _Action {
  up(Icons.arrow_upward),
  first(Icons.vertical_align_top),
  down(Icons.arrow_downward),
  last(Icons.vertical_align_bottom),
  start,
  stop,
  withdraw;

  const _Action([this.icon]);

  /// Of the moves only.
  final IconData? icon;
}

/// The header row that holds its title and three buttons with their words.
const _wordsWidth = 560.0;

class _RoomPlaylistState extends ConsumerState<RoomPlaylist> {
  final _heading = FocusNode(debugLabel: 'playlist');
  final _current = FocusNode(debugLabel: 'current-title');
  final _alternateButton = FocusNode(debugLabel: 'alternate');
  final _shuffleButton = FocusNode(debugLabel: 'shuffle');
  final _freezeButton = FocusNode(debugLabel: 'freeze');
  final _noteFocus = _NoteFocus();
  final _errorFocus = _NoteFocus();

  final Map<String, FocusNode> _handles = {};

  /// The order asked for while it is sent, or null.
  List<String>? _wanted;

  /// The entry being changed and how, or null.
  ({String id, _Action action})? _working;

  bool _puttingBack = false;
  bool _reading = false;
  bool _busy = false;
  _Note? _note;

  /// Whether [_note] is about the title in progress: it is then under it.
  bool _noteOnTop = false;

  /// Where the focus goes once a list that could not be read is.
  FocusNode? _then;

  /// The order the person's last move led to, or null (#41).
  List<String>? _left;

  late final AppLifecycleListener _lifecycle;
  bool? _visible;

  /// The person came back while something was going on: read once it ends.
  bool _late = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _comeBack);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The page stays alive behind the others: read again on the way back.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && _visible == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _comeBack());
    }
    _visible = visible;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _heading.dispose();
    _current.dispose();
    _alternateButton.dispose();
    _shuffleButton.dispose();
    _freezeButton.dispose();
    _noteFocus.dispose();
    _errorFocus.dispose();
    for (final node in _handles.values) {
      node.dispose();
    }
    super.dispose();
  }

  AppLocalizations get _labels => AppLocalizations.of(context);

  RoomTitles? get _titles => ref.read(playlistProvider(widget.roomId)).value;

  List<PlaylistEntry>? get _entries => _titles?.entries;

  /// The frozen titles, the top of the list, which nothing moves (#44).
  List<String> get _frozen => [
    for (final entry in _titles?.frozen ?? const <PlaylistEntry>[]) entry.id,
  ];

  /// The titles after the frozen ones: those that move.
  List<String> get _free => [
    for (final entry in _entries ?? const <PlaylistEntry>[])
      if (!_frozen.contains(entry.id)) entry.id,
  ];

  /// As shown: in the order asked for, while it is sent.
  List<PlaylistEntry> _ordered(List<PlaylistEntry> entries) {
    final wanted = _wanted;
    if (wanted == null) return entries;
    return [
      for (final id in wanted)
        for (final entry in entries)
          if (entry.id == id) entry,
      for (final entry in entries)
        if (!wanted.contains(entry.id)) entry,
    ];
  }

  FocusNode _handle(String id) =>
      _handles[id] ??= FocusNode(debugLabel: 'title $id');

  String _title(String workId) =>
      _titles?.titles[workId]?.shown(
        Localizations.localeOf(context).languageCode,
      ) ??
      _labels.titleUnknown;

  /// Offers the [actions], with their words, and says which one was chosen.
  /// The [moves] are above them, those that change nothing switched off.
  Future<_Action?> _choose(
    String title,
    Map<_Action, String> actions, {
    Map<_Action, bool> moves = const {},
  }) async {
    if (_busy) return null;
    _busy = true;
    final chosen = await showTiedSheet<_Action>(
      context,
      Builder(
        builder: (context) => ChoiceSheet(
          title: title,
          children: [
            if (moves.isNotEmpty) _Moves(moves: moves),
            for (final MapEntry(key: action, value: words) in actions.entries)
              TiedFocusRing(
                child: OutlinedButton(
                  key: ValueKey('playlist-${action.name}'),
                  onPressed: () => Navigator.of(context).pop(action),
                  child: Text(words, textAlign: TextAlign.center),
                ),
              ),
            TiedFocusRing(
              child: OutlinedButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(),
                child: Text(_labels.sheetClose, textAlign: TextAlign.center),
              ),
            ),
          ],
        ),
      ),
    );
    _busy = false;
    if (!mounted) return null;
    // Otherwise the change that follows reads the list.
    if (chosen == null) {
      _idle();
      _keepFocus();
    }
    return chosen;
  }

  /// What can be done with a title that waits. The one that is offered has its
  /// own button to start.
  Map<_Action, String> _actions(PlaylistEntry entry) => {
    if (_titles case final titles?
        when titles.startable(entry) && titles.next?.id != entry.id)
      _Action.start: _labels.playlistStart,
    if (entry.canStop) _Action.stop: _labels.currentStop,
    if (entry.canWithdraw)
      _Action.withdraw: entry.mine
          ? _labels.playlistWithdrawMine
          : _labels.playlistWithdrawOther,
  };

  /// Whether each move changes something, or nothing for a title alone.
  Map<_Action, bool> _moves(PlaylistEntry entry) {
    final ids = _free;
    final at = ids.indexOf(entry.id);
    if (ids.length < 2 || at < 0) return const {};
    return {
      _Action.up: at > 0,
      _Action.first: at > 0,
      _Action.down: at < ids.length - 1,
      _Action.last: at < ids.length - 1,
    };
  }

  /// Names the title above the new place: ranks may be out of date.
  Future<void> _step(String id, _Action move) async {
    final ids = _free;
    final at = ids.indexOf(id);
    if (at < 0) {
      // It left while its sheet was open.
      setState(() {
        _note = _refused;
        _noteOnTop = false;
      });
      _focus();
      return _idle();
    }
    ids.removeAt(at);
    final to = switch (move) {
      _Action.up => at - 1,
      _Action.down => at + 1,
      _Action.last => ids.length,
      _ => 0,
    }.clamp(0, ids.length);
    await _move(id, to == 0 ? _frozen.lastOrNull : ids[to - 1]);
  }

  /// The order shows at once; it is the server's again after the answer.
  Future<void> _move(String id, String? afterId) async {
    if (!_canMove()) return;
    // Someone may have changed the order while the sheet was open: the move
    // starts from theirs, and is compared with the one before.
    final left = _left;
    final late = _overtaken();
    _left = left;
    var moved = false;
    List<String>? asked;
    await _change(
      start: () {
        final entries = _entries ?? const <PlaylistEntry>[];
        final ids = [for (final entry in entries) entry.id];
        if (!ids.remove(id)) return;
        final at = afterId == null ? 0 : ids.indexOf(afterId) + 1;
        asked = _wanted = ids..insert(at, id);
        _note = null;
      },
      send: (playlists) => playlists.move(widget.roomId, id, afterId: afterId),
      then: _handle(id),
      after: (error) {
        if (error case PlaylistRefused(refusal: PlaylistRefusal.changed)) {
          _left = null;
          return _listChanged;
        }
        if (error is PlaylistRefused) return _refused;
        final entries = _entries ?? const <PlaylistEntry>[];
        final at = entries.indexWhere((e) => e.id == id);
        // After a lost answer, the list tells whether it is in its place.
        final placed =
            at >= 0 && (at == 0 ? null : entries[at - 1].id) == afterId;
        if (error == null || placed) {
          moved = true;
          if (!late) _left = asked ?? _left;
          // Not from an old list: the page then says that it is one.
          if (at >= 0 && !ref.read(playlistProvider(widget.roomId)).hasError) {
            _say(
              _labels.orderPosition(
                _title(entries[at].workId),
                at + 1,
                entries.length,
              ),
            );
          }
          return null;
        }
        return _failed(
          _labels.orderNotChanged,
          error,
          () => _move(id, afterId),
        );
      },
    );
    // Told or not, the order of that answer is the one to compare with next.
    if (mounted && moved) {
      _left ??= [for (final entry in _entries ?? const []) entry.id as String];
    }
  }

  /// One title per member in turn (#42): read who proposed what, show the
  /// order before and after, and send it only once the person applies.
  Future<void> _alternate() async {
    if (!_canMove()) return;
    if (_free.length < 2) return;
    _busy = true;
    Map<String, int>? groups;
    Object? failure;
    try {
      groups = await ref.read(playlistRepositoryProvider).groups(widget.roomId);
    } on Object catch (error) {
      failure = error;
    }
    if (!mounted) return;
    _busy = false;
    if (_late) {
      // Back in the app during the read: the list is read again, and the
      // press is not lost in silence.
      _comeBack();
      setState(() {
        _note = (
          text: _labels.orderNotChanged,
          action: _labels.loadErrorRetry,
          onAction: _alternate,
          failed: false,
        );
        _noteOnTop = false;
      });
      return _focus();
    }
    final now = _entries ?? const <PlaylistEntry>[];
    final base = [for (final entry in now) entry.id];
    if (groups == null) {
      setState(() {
        _note = _failed(_labels.orderNotChanged, failure!, _alternate);
        _noteOnTop = false;
      });
      return _focus();
    }
    if (!setEquals(groups.keys.toSet(), base.toSet())) {
      // The two reads do not hold the same titles: the list has moved.
      setState(() {
        _note = _listChanged;
        _noteOnTop = false;
      });
      ref.invalidate(playlistProvider(widget.roomId));
      return _focus();
    }
    // The frozen titles stay first, as they are (#44).
    final frozen = _frozen;
    final order = [
      ...frozen,
      ...alternate([
        for (final id in base)
          if (!frozen.contains(id)) id,
      ], groups),
    ];
    _busy = true;
    final apply = await askToAlternate(context, _previewRows(now), order);
    _busy = false;
    if (!mounted) return;
    if (!apply) {
      _focus(_alternateButton, false);
      return _idle();
    }
    await _sendOrder(
      base,
      order,
      then: _alternateButton,
      done: _labels.alternateDone,
      retry: _alternate,
    );
  }

  /// A shuffled preview of the titles after the sequence, then Apply (#43).
  Future<void> _shuffle() async {
    if (!_canMove()) return;
    final free = _free;
    if (free.length < 2) return;
    final now = _entries ?? const <PlaylistEntry>[];
    final base = [for (final entry in now) entry.id];
    final order = [
      ..._frozen,
      ...shuffled(free, ref.read(shuffleRandomProvider)),
    ];
    _busy = true;
    final apply = await askToAlternate(
      context,
      _previewRows(now),
      order,
      title: _labels.shuffle,
    );
    _busy = false;
    if (!mounted) return;
    if (!apply) {
      _focus(_shuffleButton, false);
      return _idle();
    }
    await _sendShuffled(base, order);
  }

  /// Try again sends the same order on the same base, never a new draw.
  Future<void> _sendShuffled(List<String> base, List<String> order) =>
      _sendOrder(
        base,
        order,
        then: _shuffleButton,
        done: _labels.shuffleDone,
        retry: () => _sendShuffled(base, order),
      );

  List<AlternateRow> _previewRows(List<PlaylistEntry> entries) => [
    for (final entry in entries)
      (
        id: entry.id,
        title: _title(entry.workId),
        name: entry.proposerName,
        by: entry.mine
            ? _labels.playlistByYou
            : _labels.playlistBy(entry.proposerName),
      ),
  ];

  /// One whole new order (#42, #43), with the conflict rule of #41.
  Future<void> _sendOrder(
    List<String> base,
    List<String> order, {
    required FocusNode then,
    required String done,
    required Future<void> Function() retry,
  }) async {
    await _change(
      start: () {
        _wanted = order;
        _note = null;
      },
      send: (playlists) =>
          playlists.reorder(widget.roomId, base: base, order: order),
      then: then,
      after: (error) {
        if (error case PlaylistRefused(refusal: PlaylistRefusal.changed)) {
          _left = null;
          return _listChanged;
        }
        if (error is PlaylistRefused) return _refused;
        final ids = [for (final entry in _entries ?? const []) entry.id];
        // After a lost answer, the list tells whether it went through.
        if (error == null || listEquals(ids, order)) {
          // The person's own change: nobody tells them of it (#41).
          _left = ids.cast<String>();
          _say(done);
          return null;
        }
        return _failed(_labels.orderNotChanged, error, retry);
      },
    );
  }

  /// Freezes what waits, or ends the freeze the page shows (#44).
  Future<void> _freezeOrNot() => _setFreeze(_titles?.freeze.frozen);

  /// [freeze] is the one in force at the first press, null to freeze: Try
  /// again keeps that way, whatever the page read since.
  Future<void> _setFreeze(PlaylistFreeze? freeze) async {
    if (!_canMove()) return;
    final base = [for (final entry in _entries ?? const []) entry.id as String];
    await _change(
      start: () => _note = null,
      send: (playlists) => freeze == null
          ? playlists.freeze(widget.roomId, base: base)
          : playlists.unfreeze(widget.roomId, freeze.id),
      then: _freezeButton,
      after: (error) {
        if (error case PlaylistRefused(refusal: PlaylistRefusal.changed)) {
          return _listChanged;
        }
        if (error is PlaylistRefused) return _refused;
        final now = _titles?.freeze.frozen;
        // After a lost answer, the state read again tells whether it went.
        if (error == null || (freeze == null) != (now == null)) {
          _say(freeze == null ? _labels.freezeDone : _labels.unfreezeDone);
          return null;
        }
        return _failed(
          _labels.orderNotChanged,
          error,
          () => _setFreeze(freeze),
        );
      },
    );
  }

  /// One change at a time.
  bool _canMove() {
    if (_busy) _say(_labels.playlistSending);
    return !_busy;
  }

  Future<void> _options(PlaylistEntry entry) async {
    final title = _title(entry.workId);
    final chosen = await _choose(title, _actions(entry), moves: _moves(entry));
    switch (chosen) {
      case _Action.up || _Action.first || _Action.down || _Action.last:
        await _step(entry.id, chosen!);
      case _Action.start:
        await _start(entry);
      case _Action.stop:
        await _stop(entry.id, title, inProgress: false);
      case _Action.withdraw:
        await _withdraw(entry, title);
      case null:
    }
  }

  Future<void> _currentOptions(CurrentTitle current) async {
    final title = _title(current.workId);
    final chosen = await _choose(title, {_Action.stop: _labels.currentStop});
    if (chosen != null) await _stop(current.id, title, inProgress: true);
  }

  Future<void> _start(PlaylistEntry entry) => _change(
    start: () => _working = (id: entry.id, action: _Action.start),
    send: (playlists) => playlists.start(widget.roomId, entry.id),
    onTop: true,
    then: _current,
    after: (error) {
      if (error is PlaylistRefused) return _refused;
      // After a lost answer, the page tells whether it has started.
      final started = _titles?.current?.id == entry.id;
      if (error != null && !started) {
        return _failed(_labels.currentNotStarted, error, () => _start(entry));
      }
      if (started) _say(_title(entry.workId));
      return null;
    },
  );

  Future<void> _stop(String id, String title, {required bool inProgress}) {
    var done = false;
    return _change(
      start: () => _working = (id: id, action: _Action.stop),
      send: (playlists) async => done = await playlists.stop(
        widget.roomId,
        id,
        inProgress: inProgress,
      ),
      onTop: true,
      then: _heading,
      after: (error) {
        if (error is PlaylistRefused) return _refused;
        final current = _titles?.current?.id == id;
        final waits = _entries?.any((e) => e.id == id) ?? false;
        if (error != null && (inProgress ? current : waits)) {
          return _failed(
            _labels.currentNotStopped,
            error,
            () => _stop(id, title, inProgress: inProgress),
          );
        }
        if (!current && !waits) {
          return (
            text: _labels.currentStopped(title),
            action: null,
            onAction: null,
            failed: false,
          );
        }
        // Without an answer that says it stopped, someone else moved it.
        if (!done && error == null) return _refused;
        // Nothing was watched: it is back at the front of the list.
        if (inProgress && !current) _say(_labels.currentBack(title));
        return null;
      },
    );
  }

  Future<void> _withdraw(PlaylistEntry entry, String title) => _change(
    start: () => _working = (id: entry.id, action: _Action.withdraw),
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
          _say(_labels.playlistProposedIn(room));
        }
        return null;
      },
    );
  }

  /// Whether someone has put the titles in another order since the person's own
  /// move. A title added, started or taken out is not another order. Told once:
  /// the order is then forgotten. After a failed read, nobody knows.
  bool _overtaken() {
    final list = ref.read(playlistProvider(widget.roomId));
    final left = _left;
    if (left == null || list.isLoading || list.hasError) return false;
    final now = [for (final entry in list.requireValue.entries) entry.id];
    final before = left.where(now.contains).toList();
    final same = listEquals(before, now.where(left.contains).toList());
    // Without those that have left: one that comes back has a new place.
    _left = same ? before : null;
    return !same;
  }

  /// After a read that no change of the person's asked for. The line is read out
  /// where it is: the focus stays.
  void _compare() {
    // What it offers to do is not taken away; the next read tells.
    if (_busy || _note?.action != null || !_overtaken()) return;
    setState(() {
      _note = _listChanged;
      _noteOnTop = false;
    });
  }

  /// A list read again may take away what has the focus, or move it.
  void _keepFocus() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !onTop(context)) return;
    final now = FocusManager.instance.primaryFocus;
    if (now == null || now is FocusScopeNode) {
      _focus(null, false);
    } else if (_handles.containsValue(now)) {
      revealIfHidden(now.context);
    }
  });

  void _comeBack() {
    if (!mounted || _visible == false) return;
    _late = _busy;
    if (!_busy) ref.invalidate(playlistProvider(widget.roomId));
  }

  /// Once nothing is going on any more.
  void _idle() => _late ? _comeBack() : _compare();

  _Note get _listChanged => (
    text: _labels.orderListChanged,
    action: null,
    onAction: null,
    failed: false,
  );

  void _say(String text) => SemanticsService.sendAnnouncement(
    View.of(context),
    text,
    Directionality.of(context),
  ).ignore();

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
  /// failure: the server may have taken the change all the same. With nothing to
  /// say, the focus goes to [then].
  Future<void> _change({
    required VoidCallback start,
    required Future<void> Function(PlaylistRepository playlists) send,
    required _Note? Function(Object? error) after,
    bool onTop = false,
    FocusNode? then,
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
    // The room may have been archived meanwhile: its page then says so (#61).
    if (failure is PlaylistRefused) {
      ref.invalidate(roomProvider(widget.roomId));
    }
    await _settled();
    if (!mounted) return;
    _busy = false;
    _Note? result;
    setState(() {
      _working = null;
      _wanted = null;
      _puttingBack = false;
      result = after(failure);
      _note = result ?? (_overtaken() ? _listChanged : null);
      _noteOnTop = onTop && result != null;
      _then = then;
    });
    // Another person's change does not take the place of one's own.
    _focus(then, result != null);
    if (_late) _comeBack();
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
    _focus(_then);
    _idle();
  }

  /// The button that was pressed is gone, or could not keep the focus.
  void _focus([FocusNode? then, bool toNote = true]) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !onTop(context)) return;
        final node = switch ((_note, _loadError)) {
          (final note?, _) when toNote => _noteFocus.of(note),
          (_, final error?) => _errorFocus.of(error),
          // One of the two headings may not be on the page.
          _ => [?then, _heading, _current].firstWhere((n) => n.parent != null),
        };
        if (_handles.containsValue(node)) {
          // Someone who went on meanwhile stays where they are.
          final now = FocusManager.instance.primaryFocus;
          if (now != node && now != null && now is! FocusScopeNode) return;
          node.requestFocus();
          revealIfHidden(node.context);
          return;
        }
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
      if (now.isLoading || now.hasError || _busy) return;
      final at = FocusManager.instance.primaryFocus;
      if (at is! FocusScopeNode &&
          at?.context?.findAncestorStateOfType<_RoomPlaylistState>() == this) {
        _keepFocus();
      }
      _compare();
    });
    final state = ref.watch(list);
    final entries = state.value?.entries;
    final titles = state.value;
    final current = titles?.current;
    final next = titles?.next;
    final idle = _working == null && !_puttingBack && !_reading;
    final freeze = titles?.freeze.frozen;
    final frozen = titles?.frozen ?? const <PlaylistEntry>[];
    final free = [
      for (final entry in _ordered(entries ?? const []))
        if (!frozen.contains(entry)) entry,
    ];
    final empty = entries?.isEmpty ?? false;
    final note = switch (_note) {
      final note? => _NoteCard(
        note: note,
        focus: _noteFocus,
        enabled: idle,
        working: _puttingBack ? labels.playlistSending : null,
      ),
      null => null,
    };
    final propose = Text(labels.playlistPropose, textAlign: TextAlign.center);
    const proposeKey = ValueKey('playlist-propose');
    return Padding(
      padding: const EdgeInsets.only(top: TiedSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TiedSpacing.md,
        children: [
          if (current != null || next != null)
            RoomCurrent(
              current: current,
              confirm: ConfirmSessionButton(roomId: widget.roomId),
              posterFile: current == null
                  ? null
                  : _titles?.titles[current.workId]?.posterPath,
              title: current == null ? '' : _title(current.workId),
              next: next == null ? null : _title(next.workId),
              focus: _current,
              starting: next != null && _working?.id == next.id,
              stopping: current != null && _working?.id == current.id,
              onStart: idle && next != null ? () => _start(next) : null,
              onOptions: idle && current != null
                  ? () => _currentOptions(current)
                  : null,
            ),
          if (current?.state == TitleState.toWatch)
            RoomCatchUp(roomId: widget.roomId, workId: current!.workId),
          if (pendingSessionShown(ref, widget.roomId))
            PendingSessionCard(roomId: widget.roomId),
          RoomHistoryButton(roomId: widget.roomId),
          if (_noteOnTop) ?note,
          if (!empty || current == null)
            Padding(
              padding: EdgeInsets.only(
                top: current != null || next != null ? TiedSpacing.md : 0,
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  // shortcut: words from 840 px and a row this wide, measured for the three
                  // buttons in FR and EN (#43); else the icons with their tooltips.
                  final words =
                      MediaQuery.sizeOf(context).width >= 840 &&
                      box.maxWidth >= _wordsWidth;
                  return Row(
                    children: [
                      Expanded(
                        child: TiedFocusRing(
                          child: Focus(
                            focusNode: _heading,
                            skipTraversal: true,
                            child: Semantics(
                              header: true,
                              child: Text(
                                (empty
                                        ? labels.playlistEmpty
                                        : labels.playlistTitle)
                                    .toUpperCase(),
                                semanticsLabel: empty
                                    ? labels.playlistEmpty
                                    : labels.playlistTitle,
                                style: theme.textTheme.titleLarge,
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Removed, not greyed, where the server cannot do it yet.
                      if (_free.length >= 2 &&
                          ref.watch(playlistRepositoryProvider).canReorder) ...[
                        _tool(
                          const ValueKey('playlist-alternate'),
                          _alternateButton,
                          const Icon(Icons.swap_vert),
                          labels.alternate,
                          idle ? _alternate : null,
                          words: words,
                        ),
                        _tool(
                          const ValueKey('playlist-shuffle'),
                          _shuffleButton,
                          const Icon(Icons.shuffle),
                          labels.shuffle,
                          idle ? _shuffle : null,
                          words: words,
                        ),
                      ],
                      if (!empty &&
                          entries != null &&
                          ref.watch(playlistRepositoryProvider).canFreeze)
                        _freezeToggle(
                          idle,
                          frozen: freeze != null,
                          words: words,
                        ),
                    ],
                  );
                },
              ),
            ),
          if (freeze != null)
            _freezeBanner(
              theme,
              labels.freezeTitle,
              labels.freezeBy(freeze.byName, _day(freeze.at)),
            )
          else if (titles?.freeze.unfrozen case (:final byName, :final at)?
              when !empty)
            Text(
              labels.unfrozenBy(byName, _day(at)),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: TiedTheme.of(context).palette.onSurfaceMuted,
              ),
            ),
          if (entries == null && !state.hasError) const LoadingSkeleton.rows(),
          for (final (index, entry) in frozen.indexed)
            _row(theme, index + 1, entry, frozen: true),
          if (frozen.isNotEmpty && free.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: TiedSpacing.sm),
              child: Semantics(
                header: true,
                child: Text(
                  labels.freezeAfter.toUpperCase(),
                  semanticsLabel: labels.freezeAfter,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ),
          if (free.isNotEmpty)
            if (free.length == 1)
              _row(theme, frozen.length + 1, free.single)
            else
              RoomOrder(
                above: frozen.length,
                rows: [
                  for (final entry in free)
                    (
                      entry: entry,
                      title: _title(entry.workId),
                      options: _actions(entry).isNotEmpty,
                    ),
                ],
                nodeOf: _handle,
                enabled: _working == null && !_puttingBack,
                canMove: _canMove,
                // First of those that move: just under the sequence.
                onMove: (id, after) => _move(id, after ?? _frozen.lastOrNull),
                onPressed: _options,
                builder: (row, rank, handle, lifted) => _row(
                  theme,
                  rank,
                  row.entry,
                  name: row.title,
                  handle: handle,
                  lifted: lifted,
                ),
              ),
          if (!_noteOnTop) ?note,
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
              // One filled button: confirming a session comes first (#47).
              child:
                  widget.proposeFirst &&
                      next == null &&
                      current?.state != TitleState.toWatch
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

  String _day(DateTime at) =>
      MaterialLocalizations.of(context).formatShortDate(at.toLocal());

  /// The lock: a toggle, filled in the accent while frozen (design, note 5).
  Widget _freezeToggle(bool idle, {required bool frozen, required bool words}) {
    final palette = TiedTheme.of(context).palette;
    // Its name says what a press does; the banner says the state.
    return _tool(
      const ValueKey('playlist-freeze'),
      _freezeButton,
      Icon(
        frozen ? Icons.lock : Icons.lock_open,
        color: frozen ? palette.accent : null,
      ),
      frozen ? _labels.unfreeze : _labels.freeze,
      idle ? _freezeOrNot : null,
      words: words,
    );
  }

  /// A header button: 44 px with a tooltip, or its icon and word (note 5).
  Widget _tool(
    Key key,
    FocusNode focusNode,
    Widget icon,
    String label,
    VoidCallback? onPressed, {
    required bool words,
  }) => TiedFocusRing(
    child: words
        ? TextButton.icon(
            key: key,
            focusNode: focusNode,
            onPressed: onPressed,
            icon: icon,
            label: Text(label),
          )
        : IconButton(
            key: key,
            focusNode: focusNode,
            tooltip: label,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            onPressed: onPressed,
            icon: icon,
          ),
  );

  Widget _freezeBanner(ThemeData theme, String title, String by) {
    final palette = TiedTheme.of(context).palette;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.all(TiedSpacing.lg),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(TiedRadii.card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: theme.textTheme.titleMedium),
            ),
            Text(
              by,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: palette.onSurfaceMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(
    ThemeData theme,
    int rank,
    PlaylistEntry entry, {
    String? name,
    Widget? handle,
    bool lifted = false,
    bool frozen = false,
  }) {
    final palette = TiedTheme.of(context).palette;
    final ink = lifted ? palette.onAccent : null;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: ink ?? palette.onSurfaceMuted,
    );
    final title = name ?? _title(entry.workId);
    final by = entry.mine
        ? _labels.playlistByYou
        : _labels.playlistBy(entry.proposerName);
    final why = switch (entry.state) {
      TitleState.upToDate => _labels.playlistUpToDate,
      TitleState.finished => _labels.playlistWatched,
      TitleState.toWatch || TitleState.unknown => null,
    };
    final onTap =
        (handle != null || _actions(entry).isNotEmpty) &&
            _working == null &&
            !_puttingBack
        ? () => _options(entry)
        : null;
    final ribbon = CustomPaint(
      painter: _RibbonPainter(lifted ? palette.accent : palette.surface),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 68),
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
                  child: Semantics(
                    value: frozen ? _labels.frozen : null,
                    // Without a drag, and without the sheet.
                    customSemanticsActions: handle == null
                        ? null
                        : {
                            for (final MapEntry(key: move, value: changes)
                                in _moves(entry).entries)
                              if (changes)
                                CustomSemanticsAction(
                                  label: _moveLabel(_labels, move),
                                ): () =>
                                    _step(entry.id, move),
                          },
                    child: Row(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: MediaQuery.textScalerOf(context)
                                .scale(22),
                          ),
                          child: Text(
                            '$rank',
                            style: theme.textTheme.headlineMedium?.copyWith(
                              color: ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: TiedSpacing.md),
                        // Large text needs the width more (#204).
                        if (MediaQuery.textScalerOf(context).scale(1) <=
                            1.3) ...[
                          Poster(
                            file: _titles?.titles[entry.workId]?.posterPath,
                            width: 38,
                            height: 57,
                            radius: TiedSpacing.xs,
                            placeholder: Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: palette.avatarFill,
                                borderRadius: BorderRadius.circular(
                                  TiedSpacing.xs,
                                ),
                              ),
                              child: Text(
                                title.characters
                                    .take(1)
                                    .toString()
                                    .toUpperCase(),
                                textScaler: TextScaler.noScaling,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: palette.onAvatar,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: TiedSpacing.md),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: ink,
                                ),
                              ),
                              if (_working case (:final id, :final action)
                                  // The big button says it for the title it offers.
                                  when id == entry.id &&
                                      !(action == _Action.start &&
                                          _titles?.next?.id == id))
                                Semantics(
                                  liveRegion: true,
                                  child: Text(switch (action) {
                                    _Action.start => _labels.currentStarting,
                                    _Action.stop => _labels.currentStopping,
                                    _ => _labels.playlistWithdrawing,
                                  }, style: muted),
                                )
                              else
                                Text(
                                  why == null
                                      ? by
                                      : _labels.playlistByWhy(by, why),
                                  style: muted,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (handle != null)
                handle
              else if (frozen && _actions(entry).isEmpty)
                // In place of the handle: nothing moves it (design, note 7).
                SizedBox.square(
                  dimension: 48,
                  child: Icon(Icons.lock_outline, color: ink),
                )
              else if (_actions(entry).isNotEmpty)
                TiedFocusRing(
                  child: IconButton(
                    key: ValueKey('playlist-options-${entry.workId}'),
                    tooltip: frozen ? _labels.playlistOptions(title) : null,
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    onPressed: onTap,
                    icon: Icon(
                      frozen ? Icons.lock_outline : Icons.more_horiz,
                      semanticLabel: _labels.playlistOptions(title),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    // For a finger or a mouse. The button at the end is the one that Tab and a
    // screen reader find.
    return MouseRegion(
      key: ValueKey(entry.id),
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: ribbon,
      ),
    );
  }
}

String _moveLabel(AppLocalizations labels, _Action move) => switch (move) {
  _Action.up => labels.orderUp,
  _Action.first => labels.orderFirst,
  _Action.down => labels.orderDown,
  _ => labels.orderLast,
};

/// The four moves, two by two when their words are short enough.
class _Moves extends StatelessWidget {
  const _Moves({required this.moves});

  final Map<_Action, bool> moves;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final palette = TiedTheme.of(context).palette;
    final buttons = [
      for (final MapEntry(key: move, value: changes) in moves.entries)
        TiedFocusRing(
          child: TextButton.icon(
            key: ValueKey('playlist-${move.name}'),
            style: TextButton.styleFrom(
              backgroundColor: palette.background,
              foregroundColor: palette.onSurface,
              disabledBackgroundColor: palette.background,
              minimumSize: const Size.fromHeight(50),
              alignment: AlignmentDirectional.centerStart,
              padding: const EdgeInsets.symmetric(horizontal: TiedSpacing.lg),
            ),
            onPressed: changes ? () => Navigator.of(context).pop(move) : null,
            icon: Icon(move.icon),
            label: Text(_moveLabel(labels, move)),
          ),
        ),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    if (MediaQuery.sizeOf(context).width / scale < 360) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TiedSpacing.sm,
        children: buttons,
      );
    }
    return Column(
      spacing: TiedSpacing.sm,
      children: [
        for (final pair in [buttons.take(2), buttons.skip(2)])
          Row(
            spacing: TiedSpacing.sm,
            children: [for (final button in pair) Expanded(child: button)],
          ),
      ],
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
      child: SizedBox(
        width: double.infinity,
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
                  child: working == null
                      ? Text(action)
                      : ButtonStatus(working!),
                ),
              ),
          ],
        ),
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
