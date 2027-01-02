import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/dashed_border.dart';
import '../../components/episode_range_label.dart';
import '../../components/member_avatars.dart';
import '../../components/state_views.dart';
import '../../components/whole_words.dart';
import '../../components/title_row.dart';
import '../../components/waiting_card.dart';
import '../../data/join_requests_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../sessions/pending_sessions.dart';
import 'archive_band.dart';
import 'archived_session.dart';
import 'paste_link.dart';
import 'room_archive.dart' show archiveDay;
import 'room_link.dart' show onTop;
import 'room_provider.dart';
import 'rooms_list_provider.dart';

/// The Rooms tab: the person's rooms, and the way to create one (#16).
class RoomsListScreen extends ConsumerStatefulWidget {
  const RoomsListScreen({
    super.key,
    required this.onHome,
    required this.onRoom,
    required this.onCreate,
    required this.onRequest,
    required this.onInvitation,
  });

  /// Null when there is no Home to go to (#175).
  final VoidCallback? onHome;
  final ValueChanged<String> onRoom;
  final VoidCallback onCreate;

  /// Opens a request that waits (#17).
  final ValueChanged<String> onRequest;

  /// Opens the invitation of the link that was pasted, by its token.
  final ValueChanged<String> onInvitation;

  @override
  ConsumerState<RoomsListScreen> createState() => _RoomsListScreenState();
}

class _RoomsListScreenState extends ConsumerState<RoomsListScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref
        ..invalidate(joinRequestsProvider)
        ..invalidate(myJoinRequestsProvider),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref
      ..invalidate(joinRequestsProvider)
      ..invalidate(myJoinRequestsProvider)
      ..invalidate(roomsListProvider);
    try {
      await ref.read(roomsListProvider.future);
    } on Object {
      // The page says it.
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final mine = ref.watch(myJoinRequestsProvider);
    final waiting = mine.value ?? const <MyJoinRequest>[];
    // One that no longer waits may have become a room.
    ref.listen(myJoinRequestsProvider, (before, now) {
      if (now.isLoading || now.hasError) return;
      final still = {for (final request in now.requireValue) request.id};
      if ((before?.value ?? const []).any((one) => !still.contains(one.id))) {
        ref.invalidate(roomsListProvider);
      }
    });
    final departed = ref.watch(departedRoomProvider);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final margins = roomsColumn(constraints.maxWidth);
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: margins,
            children: [
              PageHeading(title: labels.shellRooms),
              const SizedBox(height: TiedSpacing.lg),
              if (departed != null)
                _DepartedCard(departed, key: ObjectKey(departed)),
              AsyncStateView(
                // Read again, the cards stay, and the focus on them. Not when
                // another person signs in, which is no refresh, nor under the
                // words that say a room was left: it would still be there.
                value: switch (ref.watch(roomsListProvider)) {
                  AsyncData(isLoading: true, :final value)
                      when departed == null =>
                    AsyncData(value),
                  final read => read,
                },
                onRetry: ref.read(readRoomsAgainProvider),
                onSignIn: () => ref.read(authClientProvider).signOut(),
                leaveLabel: widget.onHome == null
                    ? labels.loadErrorRetry
                    : labels.shellNotFoundAction,
                onLeave: widget.onHome ?? ref.read(readRoomsAgainProvider),
                errorTitle: labels.roomsLoadError,
                builder: (all) {
                  final rooms = [
                    for (final room in all)
                      if (room.archivedAt == null) room,
                  ];
                  final archives = [
                    for (final room in all)
                      if (room.archivedAt != null) room,
                  ]..sort((a, b) => b.archivedAt!.compareTo(a.archivedAt!));
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Reading again takes it away, so the press has an effect.
                      if (mine.hasError && !mine.isLoading)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: TiedSpacing.md,
                          ),
                          child: StateCard(
                            title: labels.waitLoadError,
                            message: failureText(labels, mine.error!),
                            actionLabel: labels.loadErrorRetry,
                            onAction: () =>
                                ref.invalidate(myJoinRequestsProvider),
                          ),
                        ),
                      // A room left behind with an evening waiting: said here, or
                      // nobody would learn it (#50, QA condition 4).
                      for (final gone
                          in ref.watch(pendingSessionsProvider).values)
                        if (!all.any((room) => room.id == gone.roomId))
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: TiedSpacing.md,
                            ),
                            child: _GoneRoomCard(
                              name: gone.roomName,
                              onTap: () => widget.onRoom(gone.roomId),
                            ),
                          ),
                      for (final request in waiting)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: TiedSpacing.md,
                          ),
                          child: WaitingCard(
                            request: request,
                            onTap: () => widget.onRequest(request.id),
                          ),
                        ),
                      for (final room in rooms)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: TiedSpacing.md,
                          ),
                          child: _RoomCard(
                            room: room,
                            onTap: () => widget.onRoom(room.id),
                          ),
                        ),
                      if (rooms.isEmpty && waiting.isEmpty && mine.hasValue)
                        StateCard.empty(
                          title: labels.roomsEmptyTitle,
                          message: labels.roomsEmptyBody,
                          actionLabel: labels.roomCreate,
                          onAction: widget.onCreate,
                        )
                      else
                        SizedBox(
                          width: double.infinity,
                          child: TiedFocusRing(
                            child: OutlinedButton(
                              key: const ValueKey('rooms-create'),
                              onPressed: widget.onCreate,
                              child: Text(labels.roomCreate),
                            ),
                          ),
                        ),
                      const SizedBox(height: TiedSpacing.md),
                      Center(
                        child: PasteLinkButton(
                          onInvitation: widget.onInvitation,
                        ),
                      ),
                      if (archives.isNotEmpty) ...[
                        const SizedBox(height: TiedSpacing.xl),
                        Semantics(
                          header: true,
                          child: Text(
                            labels.archivesTitle.toUpperCase(),
                            semanticsLabel: labels.archivesTitle,
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                        ),
                        for (final room in archives)
                          Padding(
                            padding: const EdgeInsets.only(top: TiedSpacing.sm),
                            child: _ArchiveCard(
                              room: room,
                              bleed: margins.left,
                              onTap: () => widget.onRoom(room.id),
                            ),
                          ),
                      ],
                    ],
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RoomCard extends ConsumerWidget {
  const _RoomCard({required this.room, required this.onTap});

  final RoomSummary room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // Not known: nothing here, and the page of the room says why.
    final requests = room.creator
        ? ref.watch(joinRequestsProvider(room.id)).value?.length ?? 0
        : 0;
    final surface = theme.colorScheme.surfaceContainer;
    final resume = room.resumeEpisode;
    // One stop per room, for a screen reader and for the keyboard.
    return TiedFocusRing(
      radius: TiedRadii.card,
      child: MergeSemantics(
        key: ValueKey('room-card-${room.id}'),
        child: Material(
          color: surface,
          borderRadius: BorderRadius.circular(TiedRadii.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(TiedSpacing.lg),
              child: Semantics(
                button: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: TiedSpacing.sm,
                        runSpacing: TiedSpacing.xs,
                        children: [
                          Text(room.name, style: theme.textTheme.titleLarge),
                          if (ref.watch(
                            pendingSessionsProvider.select(
                              (all) => all.containsKey(room.id),
                            ),
                          ))
                            PendingTag(label: labels.pendingTag),
                          if (requests > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: TiedSpacing.md,
                                vertical: TiedSpacing.xs,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary,
                                borderRadius: BorderRadius.circular(
                                  TiedRadii.card,
                                ),
                              ),
                              child: Text(
                                labels.requestsCount(requests),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: theme.colorScheme.onPrimary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (room.members case final members?) ...[
                      const SizedBox(height: TiedSpacing.xs),
                      MemberAvatarStack(members: members, ringColor: surface),
                    ],
                    if (room.titlesKnown)
                      const SizedBox(height: TiedSpacing.md),
                    if ((room.titles?.shown(
                              Localizations.localeOf(context).languageCode,
                            ) ??
                            room.currentTitle)
                        case final title?)
                      TitleRow(
                        title: title,
                        posterFile: room.titles?.posterPath,
                        detail: resume == null
                            ? null
                            : Text(labels.resumeEpisode(resume)),
                      )
                    else if (room.titlesKnown)
                      Text(
                        labels.roomNothingPlaying,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (room.catchUp.isNotEmpty) ...[
                      const SizedBox(height: TiedSpacing.md),
                      EpisodeRangeLabel(
                        episodes: room.catchUp,
                        wrap: labels.forYouCatchUp,
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A room that is only read (#61). It opens like the others.
class _ArchiveCard extends ConsumerWidget {
  const _ArchiveCard({
    required this.room,
    required this.bleed,
    required this.onTap,
  });

  final RoomSummary room;
  final double bleed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final kept = ref.watch(
      pendingSessionsProvider.select((all) => all.containsKey(room.id)),
    );
    // Lost only once the server has said so.
    final lost =
        kept &&
        switch (ref.watch(archivedSessionLostProvider(room.id))) {
          AsyncData(value: true, isLoading: false) => true,
          _ => false,
        };
    return TiedFocusRing(
      radius: TiedRadii.card,
      child: MergeSemantics(
        key: ValueKey('archive-card-${room.id}'),
        child: ArchiveBand(
          bleed: bleed,
          onTap: onTap,
          child: Semantics(
            button: true,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      WholeWords(
                        room.name.toUpperCase(),
                        said: room.name,
                        most: 1.5,
                        style: theme.textTheme.headlineMedium!.copyWith(
                          color: muted,
                        ),
                      ),
                      Text(
                        labels.archivedOn(
                          archiveDay(context, room.archivedAt!),
                        ),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: muted,
                        ),
                      ),
                      if (kept)
                        Padding(
                          padding: const EdgeInsets.only(top: TiedSpacing.sm),
                          child: PendingTag(
                            label: lost
                                ? labels.sessionLost
                                : labels.pendingTag,
                          ),
                        ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.only(right: TiedSpacing.sm),
                  child: Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Tu as quitté Les Corbeaux", until the person looks at something else.
class _DepartedCard extends ConsumerStatefulWidget {
  const _DepartedCard(this.room, {super.key});

  final Room room;

  @override
  ConsumerState<_DepartedCard> createState() => _DepartedCardState();
}

class _DepartedCardState extends ConsumerState<_DepartedCard> {
  final _focus = FocusNode(debugLabel: 'departed');
  late final _departed = ref.read(departedRoomProvider.notifier);
  bool _seen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The page stays alive under the others and behind the other tabs.
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown && !_seen) {
      _seen = true;
      // The frame after: the shell takes the focus back when a page closes.
      final binding = WidgetsBinding.instance;
      binding.addPostFrameCallback((_) {
        binding
          ..addPostFrameCallback((_) {
            // Not from under a sheet, or when the person is elsewhere.
            if (mounted && onTop(context)) _focus.requestFocus();
          })
          ..scheduleFrame();
      });
    } else if (!shown && _seen) {
      // A provider cannot change while the tree is built.
      Future.microtask(() {
        if (mounted) _departed.said();
      }).ignore();
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: TiedSpacing.md),
      child: TiedFocusRing(
        radius: TiedRadii.card,
        child: Focus(
          focusNode: _focus,
          skipTraversal: true,
          child: StateCard(
            title: labels.leftTitle(widget.room.name),
            message: labels.roomClosedBody,
          ),
        ),
      ),
    );
  }
}

/// A dashed tag: something on this device that the server does not have
/// (#50). The words say it, not only the dashes.
class PendingTag extends StatelessWidget {
  const PendingTag({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DashedBorder(
      color: theme.colorScheme.outline,
      radius: TiedRadii.card,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: TiedSpacing.md,
          vertical: TiedSpacing.xs,
        ),
        child: Text(label, style: theme.textTheme.titleSmall),
      ),
    );
  }
}

/// The room no longer in the list, with "Envoi non confirmé". It opens the
/// page that says the room is no longer open (#50).
class _GoneRoomCard extends StatelessWidget {
  const _GoneRoomCard({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return TiedFocusRing(
      radius: TiedRadii.card,
      child: MergeSemantics(
        child: Material(
          color: theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(TiedRadii.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(TiedSpacing.lg),
              child: Semantics(
                button: true,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: TiedSpacing.sm,
                  runSpacing: TiedSpacing.xs,
                  children: [
                    Text(name, style: theme.textTheme.titleLarge),
                    PendingTag(label: labels.pendingUnconfirmed),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
