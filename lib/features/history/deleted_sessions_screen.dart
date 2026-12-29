import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink, PageHeading;
import '../../components/big_form.dart' show ButtonStatus, bigButtonStyle;
import '../../data/catalog_repository.dart' show TitleKind;
import '../../data/deletions_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/room_link.dart' show shortDay;
import '../rooms/room_loader.dart';
import '../title/work_provider.dart';
import 'history_provider.dart';
import 'history_ribbon.dart';
import 'room_history_screen.dart' show peopleOf;

/// The sessions deleted from a room, newest first (#256).
final deletedSessionsProvider = FutureProvider.autoDispose
    .family<List<DeletedSession>, String>(
      (ref, roomId) => ref.watch(deletionsRepositoryProvider).deleted(roomId),
      retry: (_, _) => null,
    );

/// What was deleted, by whom and when, with who had been there. Every
/// current member may read it, archived room included.
class DeletedSessionsScreen extends StatelessWidget {
  const DeletedSessionsScreen({
    super.key,
    required this.roomId,
    required this.onRooms,
    required this.onBack,
  });

  final String roomId;
  final VoidCallback onRooms;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => RoomLoader(
    roomId: roomId,
    onRooms: onRooms,
    builder: (view) => _Deleted(roomId: roomId, onBack: onBack),
  );
}

class _Deleted extends ConsumerWidget {
  const _Deleted({required this.roomId, required this.onBack});

  final String roomId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final history = ref.watch(roomHistoryProvider(roomId)).value;
    final state = ref.watch(deletedSessionsProvider(roomId));
    final list = state.value;
    final band = ribbonBand(context, MediaQuery.sizeOf(context).width);
    final language = Localizations.localeOf(context).languageCode;
    return SingleChildScrollView(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Padding(
            padding: const EdgeInsets.all(TiedSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Transform.translate(
                    offset: const Offset(-TiedSpacing.md, 0),
                    child: TextButtonTheme(
                      data: TextButtonThemeData(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: TiedSpacing.md,
                          ),
                        ),
                      ),
                      child: BackLink(
                        label: labels.shellBackLink(labels.historyTitle),
                        semanticsLabel: labels.historyTitle,
                        onTap: onBack,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: TiedSpacing.sm),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: PageHeading(title: labels.deletedTitle),
                ),
                const SizedBox(height: TiedSpacing.lg),
                if (state.hasError)
                  _Unavailable(
                    working: state.isLoading,
                    onRetry: () =>
                        ref.invalidate(deletedSessionsProvider(roomId)),
                  )
                else if (list == null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ButtonStatus(labels.loadingLabel),
                  )
                else
                  for (final (i, s) in list.indexed)
                    if (history?.works[s.workId] case final known?)
                      _Row(
                        key: ValueKey('deleted-${s.id}'),
                        band: band,
                        first: i == 0,
                        session: s,
                        title:
                            known.titles.shown(language) ?? labels.titleUnknown,
                        film: known.film,
                      )
                    else
                      // No session of the room is left for it: the catalog says it.
                      _Row(
                        key: ValueKey('deleted-${s.id}'),
                        band: band,
                        first: i == 0,
                        session: s,
                        // Loading and unknown are not said alike.
                        title: switch (ref.watch(workProvider(s.workId))) {
                          AsyncValue(:final value?) =>
                            value.titles.shown(language) ?? labels.titleUnknown,
                          AsyncValue(isLoading: true) => labels.loadingLabel,
                          _ => labels.titleUnknown,
                        },
                        film:
                            ref.watch(workProvider(s.workId)).value?.kind ==
                            TitleKind.film,
                      ),
                if (list != null && list.isEmpty)
                  Text(
                    labels.deletedCount(0),
                    style: theme.textTheme.bodyLarge,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.onRetry, required this.working});

  final VoidCallback onRetry;
  final bool working;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(TiedSpacing.lg),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(TiedRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TiedSpacing.md,
        children: [
          Semantics(
            header: true,
            liveRegion: true,
            child: Text(
              labels.historyLoadError.toUpperCase(),
              semanticsLabel: labels.historyLoadError,
              style: theme.textTheme.titleLarge,
            ),
          ),
          TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('deleted-retry'),
              style: bigButtonStyle(theme),
              onPressed: working ? () {} : onRetry,
              child: working
                  ? ButtonStatus(labels.loadingLabel)
                  : Text(labels.loadErrorRetry),
            ),
          ),
        ],
      ),
    );
  }
}

/// One deleted session: its episodes on the ribbon, the title, who deleted
/// it and when, who was there and who has left since.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.band,
    required this.first,
    required this.session,
    required this.title,
    required this.film,
  });

  final double band;
  final bool first;
  final DeletedSession session;
  final String title;
  final bool film;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: palette.onSurfaceMuted,
    );
    final at = session.deletedAt.toLocal();
    final day = DateUtils.isSameDay(at, DateTime.now())
        ? labels.historyToday.toLowerCase()
        : shortDay(context, session.deletedAt);
    final by = labels.deletedBy(session.deletedBy, day);
    final people = peopleOf(labels, session.others, session.attended);
    final former = session.former.isEmpty
        ? null
        : labels.deletedFormer(
            session.former.length,
            labels.listOf(session.former),
          );
    final spoken = film
        ? labels.sessionFilm
        : labels.sessionEpisodes(
            session.episodes.length,
            labels.episodeNumbersSpoken(session.episodes),
          );
    return RibbonRow(
      band: band,
      starts: first,
      people: const [],
      child: Semantics(
        container: true,
        label: [title, spoken, by, people, ?former].join(labels.listSeparator),
        excludeSemantics: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: band,
              constraints: const BoxConstraints(minHeight: 80),
              padding: EdgeInsets.fromLTRB(
                TiedSpacing.xs,
                first ? TiedSpacing.lg + TiedSpacing.xs : TiedSpacing.md,
                TiedSpacing.xs,
                TiedSpacing.sm,
              ),
              child: BandWords(
                (film
                        ? labels.sessionFilm
                        : labels.episodeNumbersKept(session.episodes))
                    .toUpperCase(),
                style: theme.textTheme.headlineMedium!.copyWith(
                  color: palette.onAccent,
                  height: 1,
                ),
              ),
            ),
            SizedBox(width: ribbonGap(band)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: TiedSpacing.md),
                  Text(title.toUpperCase(), style: theme.textTheme.titleMedium),
                  Text(by, style: muted),
                  const SizedBox(height: TiedSpacing.sm),
                  Text(people),
                  if (former != null) Text(former, style: muted),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
