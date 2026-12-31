import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart';
import '../../components/big_form.dart' show bigButtonStyle;
import '../../components/state_views.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../auth/sign_in_layout.dart';
import 'join_request_screen.dart' show DoorPage;
import 'room_archive.dart' show archiveDay;
import 'room_motion.dart';
import '../sessions/pending_session_widgets.dart' show UnconfirmedSessionCard;
import '../sessions/pending_sessions.dart';
import 'room_provider.dart';

/// Shows the room with [builder] once it is read, and otherwise why it is not
/// on screen: the same page for a room that is missing and one that is not
/// the person's.
class RoomLoader extends ConsumerWidget {
  const RoomLoader({
    super.key,
    required this.roomId,
    required this.onRooms,
    this.back,
    required this.builder,
  });

  final String roomId;
  final VoidCallback onRooms;

  /// The way back when the room could not be read; to the rooms when null.
  final Widget? back;
  final Widget Function(RoomView view) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    // Archived while it is read (#61): the page changes under the reader. Said by
    // the page in front only: the room stays built under its members.
    final shown = TickerMode.valuesOf(context).enabled;
    ref.listen(roomProvider(roomId), (before, now) {
      final at = now.value?.room.archivedAt;
      if (!shown || at == null) return;
      if (before?.value?.room.archived ?? true) return;
      SemanticsService.sendAnnouncement(
        View.of(context),
        labels.archivedReadOnly(archiveDay(context, at)),
        Directionality.of(context),
      ).ignore();
    });
    final room = ref.watch(roomProvider(roomId));
    // A room on screen stays there while it is read again, and when that fails
    // for a reason that trying again can solve.
    if (room.value case final view?
        when !room.hasError ||
            failureAction(room.error!) == FailureAction.retry) {
      return builder(view);
    }
    return room.when(
      // Retry shows the progress indicator, so the press has an effect.
      skipLoadingOnRefresh: false,
      loading: () => Center(
        child: CircularProgressIndicator(semanticsLabel: labels.loadingLabel),
      ),
      // The error itself is for developers; the page says it in words.
      error: (error, _) => PlaceholderScreen(
        back:
            back ??
            BackLink(
              label: labels.shellBackLink(labels.shellRooms),
              semanticsLabel: labels.shellBackToRooms,
              onTap: onRooms,
            ),
        title: labels.loadErrorTitle,
        body: failureText(labels, error),
        children: [
          switch (failureAction(error)) {
            FailureAction.retry => PageAction(
              label: labels.loadErrorRetry,
              onPressed: () => ref.invalidate(roomProvider(roomId)),
            ),
            FailureAction.signIn => PageAction(
              label: labels.errorSignInAgain,
              onPressed: () => ref.read(authClientProvider).signOut(),
            ),
            FailureAction.leave => PageAction(
              label: labels.noAccessAction,
              onPressed: onRooms,
            ),
          },
        ],
      ),
      data: (view) =>
          view == null &&
              (ref.read(roomsSeenProvider).contains(roomId) ||
                  ref.read(pendingSessionsProvider).containsKey(roomId))
          ? _ClosedRoom(roomId: roomId, onRooms: onRooms)
          : view == null
          ? PlaceholderScreen(
              title: labels.noAccessTitle,
              body: labels.noAccessBody,
              children: [
                PageAction(label: labels.noAccessAction, onPressed: onRooms),
              ],
            )
          : builder(view),
    );
  }
}

/// The person was in this room, and is not any more (#58). It names nobody.
class _ClosedRoom extends ConsumerStatefulWidget {
  const _ClosedRoom({required this.roomId, required this.onRooms});

  final String roomId;
  final VoidCallback onRooms;

  @override
  ConsumerState<_ClosedRoom> createState() => _ClosedRoomState();
}

class _ClosedRoomState extends ConsumerState<_ClosedRoom>
    with TickerProviderStateMixin {
  late final _motion = DoorMotion(this)..show(1);

  @override
  void initState() {
    super.initState();
    // Their strand leaves the ribbon of the room.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _motion.show(0, place: false);
      // The Rooms tab must not show it any more.
      ref.read(readRoomsAgainProvider)();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion.still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: SignInLayout(
        knot: _motion,
        // The bar of the shell already names the app.
        back: const SizedBox.shrink(),
        form: DoorPage(
          title: labels.roomClosedTitle,
          body: labels.roomClosedBody,
          children: [
            UnconfirmedSessionCard(roomId: widget.roomId),
            SizedBox(
              width: double.infinity,
              child: TiedFocusRing(
                child: FilledButton(
                  key: const ValueKey('closed-rooms'),
                  autofocus: true,
                  style: bigButtonStyle(Theme.of(context)),
                  onPressed: widget.onRooms,
                  child: Text(labels.noAccessAction),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
