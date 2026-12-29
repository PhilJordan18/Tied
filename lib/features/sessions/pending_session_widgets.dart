import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_routes.dart';
import '../../components/dashed_border.dart';
import '../../components/big_form.dart' show bigButtonStyle;
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../l10n/failure_text.dart';
import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart' show Member;
import '../../data/sessions_repository.dart'
    show SessionRefusal, SessionRefused;
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/confirm_sheet.dart';
import '../rooms/room_provider.dart';
import 'pending_session_store.dart';
import 'pending_sessions.dart';

/// Whether [PendingSessionCard] has something to show: an evening that
/// waits, or what became of the last one sent.
bool pendingSessionShown(WidgetRef ref, String roomId) =>
    ref.watch(pendingSessionsProvider).containsKey(roomId) ||
    switch (ref.watch(pendingSendProvider(roomId))) {
      PendingSendState.saved ||
      PendingSendState.refused ||
      PendingSendState.noNetwork ||
      PendingSendState.failed ||
      PendingSendState.roomMoved => true,
      _ => false,
    };

/// "Épisodes 6 à 9", or "Film".
String pendingWatched(
  AppLocalizations labels,
  PendingSession pending, {
  bool spoken = false,
}) => pending.film
    ? labels.sessionFilm
    : labels.sessionEpisodes(
        pending.episodeNumbers.length,
        spoken
            ? labels.episodeNumbersSpoken(pending.episodeNumbers)
            : labels.episodeNumbers(pending.episodeNumbers),
      );

/// "Épisodes 6 à 9 · Lina et Noah". Only those of [members] have a name.
/// [spoken] is for a screen reader.
String pendingLine(
  AppLocalizations labels,
  PendingSession pending,
  List<Member> members, {
  bool spoken = false,
}) =>
    [
          pendingWatched(labels, pending, spoken: spoken),
          labels.listOf([
            for (final member in members)
              if (pending.attendeeMembershipIds.contains(member.membershipId))
                member.displayName,
          ]),
        ]
        .where((part) => part.isNotEmpty)
        .join(spoken ? labels.listSeparator : labels.sessionSeparator);

/// On the page of a room that is no longer open (#50, UI & Design): the
/// evening that waited for it, with no action. The server is asked for its
/// key first: arrived, it says so and the evening leaves the device with the
/// page; refused as `room_unavailable`, it leaves too; absent or any other
/// failure, a 404 included, keeps it.
class UnconfirmedSessionCard extends ConsumerStatefulWidget {
  const UnconfirmedSessionCard({super.key, required this.roomId});

  final String roomId;

  @override
  ConsumerState<UnconfirmedSessionCard> createState() =>
      _UnconfirmedSessionCardState();
}

class _UnconfirmedSessionCardState
    extends ConsumerState<UnconfirmedSessionCard> {
  PendingSession? _pending;
  late Future<void> Function(String, {String? key}) _forget;
  var _saved = false;
  var _answered = false;

  @override
  void initState() {
    super.initState();
    // Read now: a ref cannot be used once the page is gone.
    _pending = ref.read(pendingSessionsProvider)[widget.roomId];
    _forget = ref.read(pendingSessionsProvider.notifier).forget;
    if (_pending case final pending?) _ask(pending);
  }

  Future<void> _ask(PendingSession pending) async {
    final sessions = ref.read(sessionsRepositoryProvider);
    try {
      final id = await sessions.confirmation(
        roomId: pending.roomId,
        key: pending.key,
      );
      // Null only answers someone still in the room: its reading failed for
      // a moment, so the evening stays (QA, #50).
      _answered = id != null;
      if (id != null && mounted) setState(() => _saved = true);
    } on DataFailure catch (failure) {
      // The database's refusal is an answer: this person is out of the room,
      // or its session was deleted (#256). Any other failure, a passing 404
      // included, keeps the evening.
      _answered =
          isRoomUnavailable(failure) ||
          failure is SessionRefused &&
              failure.refusal == SessionRefusal.deleted;
    } on Object {
      // Not an answer.
    }
  }

  @override
  void dispose() {
    // After the frame: a provider cannot change while the tree is torn down.
    final roomId = widget.roomId;
    final key = _pending?.key;
    if (key != null && _answered) {
      Future.microtask(() => _forget(roomId, key: key)).ignore();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pending;
    if (pending == null) return const SizedBox.shrink();
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      // Apart from the button under it.
      padding: const EdgeInsets.only(bottom: TiedSpacing.md),
      child: DashedBorder(
        color: theme.colorScheme.outline,
        radius: TiedRadii.card,
        child: Padding(
          padding: const EdgeInsets.all(TiedSpacing.md),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: TiedSpacing.xs,
              children: [
                Text(
                  _saved ? labels.pendingSaved : labels.pendingUnconfirmed,
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  pendingWatched(labels, pending),
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The room's evening that the server has not answered yet (#50): what was
/// watched and who was there, and what can be done with it. Nothing when no
/// evening waits.
class PendingSessionCard extends ConsumerWidget {
  const PendingSessionCard({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(
      pendingSessionsProvider.select((all) => all[roomId]),
    );
    final send = ref.watch(pendingSendProvider(roomId));
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    String? statusOf(PendingSendState send) => switch (send) {
      PendingSendState.sending => labels.playlistSending,
      PendingSendState.saved => labels.pendingSaved,
      PendingSendState.noNetwork => labels.pendingNoNetwork,
      PendingSendState.failed => failureText(
        labels,
        ref.read(pendingSendProvider(roomId).notifier).failure ??
            const DataFailure(FailureKind.unexpected),
      ),
      PendingSendState.roomMoved => labels.pendingRoomMoved,
      PendingSendState.refused => switch (ref
          .read(pendingSendProvider(roomId).notifier)
          .refusal) {
        SessionRefusal.archived => labels.sessionArchived,
        SessionRefusal.cycleClosed => labels.sessionCycleClosed,
        SessionRefusal.deleted => labels.sessionDeletedFromRoom,
        _ => labels.sessionAttendeeLeft,
      },
      _ => null,
    };
    ref.listen(pendingSendProvider(roomId), (_, now) {
      // Each answer is read once (docs/accessibility.md, Announcements).
      final said = statusOf(now);
      if (said == null) return;
      SemanticsService.sendAnnouncement(
        View.of(context),
        said,
        Directionality.of(context),
      ).ignore();
    });
    final status = send == PendingSendState.sending ? null : statusOf(send);
    if (pending == null) {
      return status == null
          ? const SizedBox.shrink()
          : Text(status, style: theme.textTheme.bodyMedium);
    }
    final members =
        ref.watch(roomProvider(roomId)).value?.members ?? const <Member>[];
    final detail = pendingLine(labels, pending, members);
    final spokenDetail = pendingLine(labels, pending, members, spoken: true);
    // Its session was deleted since (#256): said on a card of its own, and the
    // evening leaves the device only when the person closes it.
    if (send == PendingSendState.refused &&
        ref.read(pendingSendProvider(roomId).notifier).refusal ==
            SessionRefusal.deleted) {
      return TiedFocusRing(
        radius: TiedRadii.card,
        child: Semantics(
          button: true,
          onTapHint: labels.sheetClose,
          child: InkWell(
            key: ValueKey('pending-deleted-$roomId'),
            borderRadius: BorderRadius.circular(TiedRadii.card),
            onTap: () =>
                ref.read(pendingSendProvider(roomId).notifier).dismiss(),
            child: Container(
              padding: const EdgeInsets.all(TiedSpacing.md),
              decoration: BoxDecoration(
                border: Border.all(
                  color: theme.colorScheme.outline,
                  width: TiedSizes.stateOutline,
                ),
                borderRadius: BorderRadius.circular(TiedRadii.card),
              ),
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: TiedSpacing.xs,
                  children: [
                    Text(
                      labels.sessionDeletedFromRoom,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      detail,
                      semanticsLabel: spokenDetail,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return DashedBorder(
      color: theme.colorScheme.outline,
      radius: TiedRadii.card,
      child: TiedFocusRing(
        radius: TiedRadii.card,
        // Pressable while sending, so that it keeps the focus.
        child: InkWell(
          key: ValueKey('pending-session-$roomId'),
          borderRadius: BorderRadius.circular(TiedRadii.card),
          onTap: () => _choices(context, ref, pending),
          child: Padding(
            padding: const EdgeInsets.all(TiedSpacing.md),
            // One stop, said as a button, like the rooms' cards.
            child: MergeSemantics(
              child: Semantics(
                button: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: TiedSpacing.xs,
                  children: [
                    Text(
                      labels.sessionNotSaved,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      detail,
                      semanticsLabel: spokenDetail,
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (send == PendingSendState.sending)
                      Text(labels.playlistSending)
                    else if (status != null)
                      Text(status, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _choices(
    BuildContext context,
    WidgetRef ref,
    PendingSession pending,
  ) async {
    if (ref.read(pendingSendProvider(roomId)) == PendingSendState.sending) {
      return;
    }
    final labels = AppLocalizations.of(context);
    final send = ref.read(pendingSendProvider(roomId).notifier);
    // The sheet is on the root navigator; the card's own would close the page.
    void close() => Navigator.of(context, rootNavigator: true).pop();
    await showTiedSheet<void>(
      context,
      ChoiceSheet(
        title: labels.sessionNotSaved,
        children: [
          TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('pending-send'),
              autofocus: true,
              onPressed: () {
                close();
                send.send();
              },
              child: Text(labels.pendingSend),
            ),
          ),
          TiedFocusRing(
            child: OutlinedButton(
              key: const ValueKey('pending-edit'),
              onPressed: () async {
                close();
                if (await send.mayEdit() && context.mounted) {
                  context.go(AppPaths.session(roomId));
                }
              },
              child: Text(labels.pendingEdit),
            ),
          ),
          TiedFocusRing(
            child: OutlinedButton(
              key: const ValueKey('pending-erase'),
              onPressed: () {
                close();
                send.erase();
              },
              child: Text(labels.pendingErase),
            ),
          ),
          TiedFocusRing(
            child: TextButton(onPressed: close, child: Text(labels.sheetClose)),
          ),
        ],
      ),
    );
  }
}

/// "Envoyer la séance" in place of "Confirmer la séance" while an evening of
/// the room waits, and "Revoir la séance" once someone confirmed meanwhile.
/// Null when nothing waits: the page keeps its usual button.
Widget? pendingSessionButton(
  BuildContext context,
  WidgetRef ref,
  String roomId,
) {
  if (!ref.watch(pendingSessionsProvider).containsKey(roomId)) return null;
  final labels = AppLocalizations.of(context);
  final send = ref.watch(pendingSendProvider(roomId));
  final moved = send == PendingSendState.roomMoved;
  return TiedFocusRing(
    child: FilledButton(
      key: const ValueKey('pending-send-button'),
      style: bigButtonStyle(Theme.of(context)),
      onPressed: switch (send) {
        // Pressable while sending, so that it keeps the focus; send() waits.
        // Reviewing opens the confirm screen with what was chosen (#50).
        _ when moved => () => context.go(AppPaths.session(roomId)),
        _ => ref.read(pendingSendProvider(roomId).notifier).send,
      },
      child: Text(
        moved ? labels.pendingReview : labels.pendingSend,
        textAlign: TextAlign.center,
      ),
    ),
  );
}
