import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink;
import '../../components/state_views.dart';
import '../../components/title_row.dart';
import '../../components/whole_words.dart';
import '../../data/archive_repository.dart';
import '../../data/playlist_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../history/deleted_sessions_screen.dart' show deletedSessionsProvider;
import '../history/history_provider.dart';
import '../history/room_history_screen.dart';
import 'archive_band.dart';
import 'archived_session.dart';
import 'member_removal.dart';
import 'member_row.dart';
import 'room_departure.dart';
import 'room_link.dart' show RoomLinkActions;
import 'room_provider.dart';

/// Who asked for the archive and who agreed (#60).
final archiveRequestProvider = FutureProvider.autoDispose
    .family<ArchiveRequest?, String>(
      (ref, roomId) => ref.watch(archiveRepositoryProvider).latest(roomId),
      retry: (_, _) => null,
    );

enum ArchiveTab { playlist, sessions, members }

/// The day a room was archived, on this device: "28 déc. 2026".
String archiveDay(BuildContext context, DateTime at) =>
    MaterialLocalizations.of(context).formatShortDate(at.toLocal());

/// A room that is only read (#61). Every action is gone, not disabled.
class ArchivedRoom extends ConsumerStatefulWidget {
  const ArchivedRoom({
    super.key,
    required this.view,
    required this.onRooms,
    this.onCorrections,
    this.tab = ArchiveTab.playlist,
    this.leave,
  });

  final RoomView view;
  final VoidCallback onRooms;

  /// Opens every correction of a session (#51).
  final ValueChanged<String>? onCorrections;

  /// The one the address of the page opens.
  final ArchiveTab tab;

  /// The way out held by the page this one replaced: a question opened there
  /// must find its button and its error here.
  final Widget? leave;

  @override
  ConsumerState<ArchivedRoom> createState() => _ArchivedRoomState();
}

class _ArchivedRoomState extends ConsumerState<ArchivedRoom> {
  late ArchiveTab _tab = widget.tab;
  final _tabs = {for (final one in ArchiveTab.values) one: FocusNode()};

  String get _roomId => widget.view.room.id;

  @override
  void dispose() {
    for (final node in _tabs.values) {
      node.dispose();
    }
    super.dispose();
  }

  Future<void> _refresh() async {
    ref
      ..invalidate(archiveRequestProvider(_roomId))
      ..invalidate(archivedSessionLostProvider(_roomId))
      ..invalidate(playlistProvider(_roomId))
      ..invalidate(roomHistoryProvider(_roomId))
      ..invalidate(deletedSessionsProvider(_roomId))
      ..invalidate(roomProvider(_roomId));
    try {
      await ref.read(roomProvider(_roomId).future);
    } on Object {
      // The page says it.
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final room = widget.view.room;
    final playlist = ref.watch(playlistShownProvider);
    final tab = playlist ? _tab : ArchiveTab.members;
    final by = _by(labels);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final margins = roomsColumn(constraints.maxWidth);
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: margins,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      // Its words start where the name of the room does.
                      Transform.translate(
                        offset: const Offset(-TiedSpacing.md, 0),
                        child: BackLink(
                          label: labels.shellBackLink(labels.shellRooms),
                          semanticsLabel: labels.shellBackToRooms,
                          onTap: widget.onRooms,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(color: muted),
                          borderRadius: BorderRadius.circular(TiedSpacing.sm),
                        ),
                        child: Text(
                          labels.archiveTag,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: TiedSpacing.sm),
                WholeWords.title(
                  room.name,
                  style: theme.textTheme.headlineLarge!.copyWith(color: muted),
                ),
                const SizedBox(height: TiedSpacing.lg),
                ArchiveBand(
                  bleed: margins.left,
                  child: MergeSemantics(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          labels.archivedReadOnly(
                            archiveDay(context, room.archivedAt!),
                          ),
                          // On one line on a phone.
                          style: theme.textTheme.titleMedium?.copyWith(
                            letterSpacing: 0,
                          ),
                        ),
                        if (by != null)
                          Text(
                            by,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                ArchivedSessionCard(
                  roomId: _roomId,
                  members: widget.view.members,
                  onGone: () => _tabs[tab]!.requestFocus(),
                ),
                const SizedBox(height: TiedSpacing.md),
                if (playlist) _tabRow(labels, tab),
                const SizedBox(height: TiedSpacing.md),
                switch (tab) {
                  ArchiveTab.playlist => _playlist(labels),
                  ArchiveTab.sessions => RoomHistoryList(
                    view: widget.view,
                    onRoom: () => ref.invalidate(roomProvider(_roomId)),
                    onCorrections: widget.onCorrections,
                  ),
                  ArchiveTab.members => Column(
                    spacing: TiedSpacing.sm,
                    children: [
                      for (final member in widget.view.members)
                        MemberRow(
                          member: member,
                          viewer: member.id == widget.view.viewer,
                          // Nobody runs an archive.
                          role: false,
                        ),
                      widget.leave ??
                          _LeaveArchive(
                            view: widget.view,
                            onRooms: widget.onRooms,
                          ),
                    ],
                  ),
                },
              ],
            ),
          );
        },
      ),
    );
  }

  /// One stop for the keyboard; the arrows go from one to the next.
  Widget _tabRow(AppLocalizations labels, ArchiveTab tab) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    void move(int step) {
      const all = ArchiveTab.values;
      final next = all[(tab.index + step) % all.length];
      setState(() => _tab = next);
      _tabs[next]!.requestFocus();
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => move(1),
      },
      child: Wrap(
        spacing: TiedSpacing.sm,
        runSpacing: TiedSpacing.xs,
        children: [
          for (final one in ArchiveTab.values)
            MergeSemantics(
              child: Semantics(
                inMutuallyExclusiveGroup: true,
                child: TiedFocusRing(
                  radius: TiedSizes.button / 2,
                  child: ChoiceChip(
                    key: ValueKey('archive-${one.name}'),
                    focusNode: _tabs[one]!..skipTraversal = one != tab,
                    showCheckmark: false,
                    padding: const EdgeInsets.symmetric(
                      horizontal: TiedSpacing.sm,
                      vertical: 10,
                    ),
                    label: Text(
                      switch (one) {
                        ArchiveTab.playlist => labels.archivePlaylist,
                        ArchiveTab.sessions => labels.archiveSessions,
                        ArchiveTab.members => labels.membersTitle,
                      },
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: one == tab
                            ? palette.onAccent
                            : palette.onSurface,
                      ),
                    ),
                    selected: one == tab,
                    onSelected: (_) => setState(() => _tab = one),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Null when it is not known: nothing is guessed.
  String? _by(AppLocalizations labels) {
    final state = ref.watch(archiveRequestProvider(_roomId));
    if (!state.hasValue || state.hasError) return null;
    final request = state.value;
    if (request != null && request.state == ArchiveState.agreed) {
      final agreedBy = request.agreedBy;
      return agreedBy == null
          ? null
          : labels.archivedBy(request.askedBy, agreedBy);
    }
    // Without a yes, only someone alone archives.
    return widget.view.members.length == 1 ? labels.archivedByYou : null;
  }

  Widget _playlist(AppLocalizations labels) {
    // Only for where a title stopped: without it, that line is missing.
    final history = ref.watch(roomHistoryProvider(_roomId)).value;
    return AsyncStateView(
      value: ref.watch(playlistProvider(_roomId)),
      onRetry: () => ref.invalidate(playlistProvider(_roomId)),
      onSignIn: () => ref.read(authClientProvider).signOut().ignore(),
      leaveLabel: labels.noAccessAction,
      onLeave: widget.onRooms,
      errorTitle: labels.playlistLoadError,
      builder: (all) {
        final current = all.current;
        final rows = [
          if (current != null)
            (
              work: current.workId,
              state: current.state,
              resume: current.resume,
            ),
          for (final entry in all.entries)
            (work: entry.workId, state: entry.state, resume: null),
        ];
        if (rows.isEmpty) {
          return Text(
            labels.playlistEmpty,
            style: Theme.of(context).textTheme.titleMedium,
          );
        }
        return Column(
          spacing: TiedSpacing.sm,
          children: [
            for (final row in rows)
              ReadRow(
                child: TitleRow(
                  title:
                      all.titles[row.work]?.shown(
                        Localizations.localeOf(context).languageCode,
                      ) ??
                      labels.titleUnknown,
                  posterFile: all.titles[row.work]?.posterPath,
                  detail: switch (_stopped(labels, row, history)) {
                    final line? => Text(line),
                    null => null,
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  /// Where the room stopped with a title. Null when that is not certain: a
  /// title is never said unwatched because its sessions were not read.
  static String? _stopped(
    AppLocalizations labels,
    ({String work, TitleState state, int? resume}) row,
    RoomHistory? history,
  ) {
    switch (row.state) {
      case TitleState.finished:
        return labels.historyFinished;
      case TitleState.upToDate:
        return labels.currentUpToDate;
      case TitleState.unknown:
        return null;
      case TitleState.toWatch:
    }
    final last = history?.sessions
        .where((session) => session.workId == row.work)
        .firstOrNull;
    final next = row.resume ?? history?.resumes[last?.cycleId];
    if (next != null && next > 1) return labels.archiveStopped(next - 1);
    return history == null || history.more || last != null
        ? null
        : labels.archiveNever;
  }
}

/// The only thing to do in an archive.
class _LeaveArchive extends ConsumerStatefulWidget {
  const _LeaveArchive({required this.view, required this.onRooms});

  final RoomView view;
  final VoidCallback onRooms;

  @override
  ConsumerState<_LeaveArchive> createState() => _LeaveArchiveState();
}

class _LeaveArchiveState extends ConsumerState<_LeaveArchive>
    with RoomLinkActions, MemberRemoval, RoomDeparture {
  @override
  String get roomId => widget.view.room.id;

  @override
  VoidCallback get onRooms => widget.onRooms;

  @override
  VoidCallback get onRoom =>
      () => ref.invalidate(roomProvider(roomId));

  @override
  Widget build(BuildContext context) => buildLeave(widget.view);
}
