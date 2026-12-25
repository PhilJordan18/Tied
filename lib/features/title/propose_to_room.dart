import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart';
import '../../components/state_views.dart';
import '../../data/playlist_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../session/name_gate.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart' show SignInLayout;
import '../rooms/confirm_sheet.dart';
import '../rooms/room_playlist.dart' show NoteBox;
import '../rooms/room_provider.dart';

/// A room to propose a title to, and who already proposed it there.
typedef _Choice = ({Room room, String? by, bool mine});

final _choicesProvider = FutureProvider.autoDispose
    .family<List<_Choice>, String>((ref, workId) async {
      final viewer = ref.watch(sessionGateProvider).currentMemberId;
      if (viewer == null) return const [];
      final playlists = ref.watch(playlistRepositoryProvider);
      final roomsCall = ref.watch(roomsRepositoryProvider).rooms(viewer);
      final proposedCall = playlists.proposedIn(workId);
      // Lets the DataFailure of a call through, as `.wait` would not.
      await Future.wait([roomsCall, proposedCall]);
      final proposed = await proposedCall;
      return Future.wait([
        for (final room in await roomsCall)
          if (!room.archived)
            () async {
              final by = proposed[room.id];
              // Two members can have the same name: only the list tells. A
              // title in progress is not in it, and keeps the name.
              final mine =
                  by != null &&
                  (await playlists.playlist(room.id))
                      .any((entry) => entry.mine && entry.workId == workId);
              return (room: room, by: by, mine: mine);
            }(),
      ]);
    }, retry: (_, _) => null);

/// Proposes a title to one of the person's rooms (#38). Takes no room while
/// the playlist is not shown.
class ProposeToRoom extends ConsumerStatefulWidget {
  const ProposeToRoom({
    super.key,
    required this.workId,
    required this.onNewRoom,
    required this.onNameNeeded,
    required this.onSignIn,
  });

  final String workId;
  final VoidCallback onNewRoom;

  /// Proposing needs a display name.
  final VoidCallback onNameNeeded;
  final VoidCallback onSignIn;

  @override
  ConsumerState<ProposeToRoom> createState() => _ProposeToRoomState();
}

class _ProposeToRoomState extends ConsumerState<ProposeToRoom> {
  /// Where it has just been proposed.
  String? _room;

  /// One for both buttons: the focus stays when one replaces the other.
  final _focus = FocusNode(debugLabel: 'propose-to-room');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final room = await showTiedSheet<Room>(
      context,
      _RoomPicker(
        workId: widget.workId,
        onNewRoom: widget.onNewRoom,
        onNameNeeded: widget.onNameNeeded,
        onSignIn: widget.onSignIn,
      ),
    );
    if (room != null && mounted) setState(() => _room = room.name);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(playlistShownProvider)) return const SizedBox.shrink();
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final room = _room;
    return Container(
      padding: const EdgeInsets.only(top: TiedSpacing.lg),
      width: SignInLayout.formWidth,
      child: TiedFocusRing(
        // Outlined once done: nothing is left to do first, but the title can
        // still go to another room.
        child: room == null
            ? FilledButton(
                key: const ValueKey('propose-to-room'),
                focusNode: _focus,
                style: bigButtonStyle(theme),
                onPressed: _choose,
                child: Text(
                  labels.playlistProposeTo,
                  textAlign: TextAlign.center,
                ),
              )
            : OutlinedButton(
                key: const ValueKey('propose-to-room'),
                focusNode: _focus,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(64),
                  textStyle: theme.textTheme.titleMedium,
                ),
                onPressed: _choose,
                child: DefaultTextStyle.merge(
                  textAlign: TextAlign.center,
                  child: ButtonStatus(
                    labels.playlistProposedIn(room),
                    done: true,
                  ),
                ),
              ),
      ),
    );
  }
}

class _RoomPicker extends ConsumerStatefulWidget {
  const _RoomPicker({
    required this.workId,
    required this.onNewRoom,
    required this.onNameNeeded,
    required this.onSignIn,
  });

  final String workId;
  final VoidCallback onNewRoom;
  final VoidCallback onNameNeeded;
  final VoidCallback onSignIn;

  @override
  ConsumerState<_RoomPicker> createState() => _RoomPickerState();
}

class _RoomPickerState extends ConsumerState<_RoomPicker> {
  final _close = FocusNode(debugLabel: 'picker-close');
  final _again = FocusNode(debugLabel: 'picker-again');

  Room? _sending;

  /// The last proposal that did not go through, and why.
  ({Room room, Object error})? _problem;

  @override
  void dispose() {
    _close.dispose();
    _again.dispose();
    super.dispose();
  }

  void _leaveFor(VoidCallback open) {
    Navigator.of(context).pop();
    open();
  }

  Future<void> _propose(Room room) async {
    if (_sending != null) return;
    setState(() {
      _sending = room;
      _problem = null;
    });
    final readListAgain = ref.read(readPlaylistAgainProvider);
    Object? failure;
    try {
      await ref
          .read(playlistRepositoryProvider)
          .propose(room.id, widget.workId);
    } on Object catch (error) {
      failure = error;
    }
    // Also after a failure: the server may have taken it all the same.
    readListAgain(room.id);
    if (!mounted) return;
    if (failure == null) return Navigator.of(context).pop(room);
    final refusal = failure is PlaylistRefused ? failure.refusal : null;
    if (refusal == PlaylistRefusal.displayNameRequired) {
      final gate = ref.read(nameGateProvider);
      await gate.load();
      if (!mounted) return;
      // With a name the router would come straight back here.
      if (gate.state != NameState.present) {
        return _leaveFor(widget.onNameNeeded);
      }
    }
    final choices = _choicesProvider(widget.workId);
    ref.invalidate(choices);
    var now = const <_Choice>[];
    try {
      now = await ref.read(choices.future);
    } on Object {
      // Said in the sheet.
    }
    if (!mounted) return;
    final taken = now.where((one) => one.room.id == room.id).firstOrNull;
    // The answer was lost, not the proposal.
    if (taken?.mine ?? false) return Navigator.of(context).pop(room);
    final labels = AppLocalizations.of(context);
    setState(() {
      _sending = null;
      if (taken?.by == null) _problem = (room: room, error: failure!);
    });
    if (taken?.by case final name?) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        labels.playlistAlreadyBy(name),
        Directionality.of(context),
      ).ignore();
    }
    // The room that was pressed could not keep the focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final node = _again.context == null ? _close : _again;
      node.requestFocus();
      Scrollable.ensureVisible(node.context!).ignore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final provider = _choicesProvider(widget.workId);
    final state = ref.watch(provider);
    final choices = state.value;
    final none = choices?.isEmpty ?? false;
    final loadError = state.isLoading ? null : state.error;
    return ChoiceSheet(
      title: none ? labels.playlistNoRoom : labels.playlistWhichRoom,
      children: [
        // After a failed proposal the rooms already read stay.
        if (loadError != null && choices == null)
          StateCard(
            title: labels.playlistRoomsError,
            message: failureText(labels, loadError),
            actionLabel: failureAction(loadError) == FailureAction.signIn
                ? labels.errorSignInAgain
                : labels.loadErrorRetry,
            onAction: failureAction(loadError) == FailureAction.signIn
                ? () => _leaveFor(widget.onSignIn)
                : () {
                    // This button goes away.
                    _close.requestFocus();
                    ref.invalidate(provider);
                  },
          )
        else if (choices == null)
          const LoadingSkeleton.rows(count: 2)
        else if (none)
          TiedFocusRing(
            child: FilledButton(
              autofocus: true,
              style: bigButtonStyle(theme),
              onPressed: () => _leaveFor(widget.onNewRoom),
              child: Text(labels.roomCreate),
            ),
          )
        else ...[
          for (final choice in choices) _room(labels, theme, choice),
          if (_problem case final problem?) ..._failed(labels, theme, problem),
        ],
        TiedFocusRing(
          child: OutlinedButton(
            focusNode: _close,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(labels.sheetCancel),
          ),
        ),
      ],
    );
  }

  List<Widget> _failed(
    AppLocalizations labels,
    ThemeData theme,
    ({Room room, Object error}) problem,
  ) {
    final error = problem.error;
    final action = error is PlaylistRefused
        ? FailureAction.leave
        : failureAction(error);
    return [
      NoteBox(
        child: Semantics(
          liveRegion: true,
          child: Text(
            error is PlaylistRefused
                ? labels.playlistNotPossible
                : labels.playlistNotProposed,
            style: theme.textTheme.titleMedium,
          ),
        ),
      ),
      if (action != FailureAction.leave)
        TiedFocusRing(
          child: OutlinedButton(
            focusNode: _again,
            onPressed: action == FailureAction.signIn
                ? () => _leaveFor(widget.onSignIn)
                : () => _propose(problem.room),
            child: Text(
              action == FailureAction.signIn
                  ? labels.errorSignInAgain
                  : labels.loadErrorRetry,
            ),
          ),
        ),
    ];
  }

  Widget _room(AppLocalizations labels, ThemeData theme, _Choice choice) {
    final palette = TiedTheme.of(context).palette;
    final (:room, :by, :mine) = choice;
    final sending = _sending?.id == room.id;
    return TiedFocusRing(
      child: FilledButton(
        key: ValueKey('propose-room-${room.id}'),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(60),
          // Taken is not dimmed: who proposed it must stay readable.
          disabledBackgroundColor: by != null
              ? palette.background
              : sending
              ? palette.accent
              : null,
          disabledForegroundColor: by != null
              ? palette.onSurfaceMuted
              : sending
              ? palette.onAccent
              : null,
        ),
        onPressed: by == null && _sending == null ? () => _propose(room) : null,
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: TiedSpacing.md,
            children: [
              Text(
                room.name.toUpperCase(),
                semanticsLabel: room.name,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: by != null
                      ? palette.onSurfaceMuted
                      : _sending != null && !sending
                      ? theme.disabledColor
                      : palette.onAccent,
                ),
              ),
              if (by != null)
                Text(
                  mine
                      ? labels.playlistAlreadyByYou
                      : labels.playlistAlreadyBy(by),
                )
              else if (sending)
                ButtonStatus(labels.playlistSending),
            ],
          ),
        ),
      ),
    );
  }
}
