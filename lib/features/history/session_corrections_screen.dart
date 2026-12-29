import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink, PageHeading;
import '../../components/big_form.dart' show ButtonStatus, bigButtonStyle;
import '../../data/corrections_repository.dart';
import '../../data/history_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/room_link.dart' show shortDay;
import '../rooms/room_loader.dart';
import 'history_provider.dart';
import 'history_ribbon.dart';
import 'room_history_screen.dart' show peopleOf;

/// Every correction of a session, newest first (#51).
final sessionCorrectionsProvider = FutureProvider.autoDispose
    .family<List<SessionCorrection>, String>(
      (ref, sessionId) =>
          ref.watch(correctionsRepositoryProvider).corrections(sessionId),
      retry: (_, _) => null,
    );

/// The corrections of a session, newest first, then the session as it was
/// first confirmed (#51). Every current member may read them.
class SessionCorrectionsScreen extends StatelessWidget {
  const SessionCorrectionsScreen({
    super.key,
    required this.roomId,
    required this.sessionId,
    required this.onRooms,
    required this.onBack,
  });

  final String roomId;
  final String sessionId;
  final VoidCallback onRooms;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => RoomLoader(
    roomId: roomId,
    onRooms: onRooms,
    builder: (view) =>
        _Corrections(roomId: roomId, sessionId: sessionId, onBack: onBack),
  );
}

class _Corrections extends ConsumerWidget {
  const _Corrections({
    required this.roomId,
    required this.sessionId,
    required this.onBack,
  });

  final String roomId;
  final String sessionId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final history = ref.watch(roomHistoryProvider(roomId)).value;
    final session = history?.sessions
        .where((s) => s.id == sessionId)
        .firstOrNull;
    final work = history?.works[session?.workId];
    final title =
        work?.titles.shown(Localizations.localeOf(context).languageCode) ??
        labels.titleUnknown;
    final film = work?.film ?? false;
    final state = ref.watch(sessionCorrectionsProvider(sessionId));
    final list = state.value;
    final band = ribbonBand(context, MediaQuery.sizeOf(context).width);
    // One strand per person, in the same place on every row.
    final strands = list == null || list.isEmpty
        ? const <List<bool>>[]
        : strandsOfPeople([
            for (final c in list)
              (others: c.othersAfter, attended: c.attendedAfter),
            (
              others: list.last.othersBefore ?? list.last.othersAfter,
              attended: list.last.attendedBefore ?? list.last.attendedAfter,
            ),
          ]);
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
                  // Its words start at 16, as the title's: not its padding.
                  child: Transform.translate(
                    offset: const Offset(-TiedSpacing.md, 0),
                    // 12 px of padding at any text size.
                    child: TextButtonTheme(
                      data: TextButtonThemeData(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: TiedSpacing.md,
                          ),
                        ),
                      ),
                      child: BackLink(
                        label: labels.shellBackLink(title),
                        semanticsLabel: title,
                        onTap: onBack,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: TiedSpacing.sm),
                // One word: smaller rather than cut in two.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: PageHeading(title: labels.correctionsTitle),
                ),
                if (session != null)
                  Text(
                    labels.correctionsSessionOf(
                      shortDay(context, session.confirmedAt),
                    ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.onSurfaceMuted,
                    ),
                  ),
                const SizedBox(height: TiedSpacing.lg),
                if (state.hasError)
                  _Unavailable(
                    working: state.isLoading,
                    onRetry: () =>
                        ref.invalidate(sessionCorrectionsProvider(sessionId)),
                  )
                else if (list == null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ButtonStatus(labels.loadingLabel),
                  )
                else ...[
                  for (final (i, c) in list.indexed)
                    _Row(
                      key: ValueKey('correction-${c.revision}'),
                      band: band,
                      first: i == 0,
                      strands: strands[i],
                      episodes: c.episodesAfter,
                      episodesBefore: c.episodesBefore,
                      film: film,
                      head: labels.correctionsBy(c.correctedBy),
                      day: _day(context, c.correctedAt),
                      people: c.peopleChanged
                          ? peopleOf(labels, c.othersAfter, c.attendedAfter)
                          : null,
                      peopleBefore: c.peopleChanged
                          ? peopleOf(
                              labels,
                              c.othersBefore ?? c.othersAfter,
                              c.attendedBefore ?? c.attendedAfter,
                            )
                          : null,
                    ),
                  if (list.isNotEmpty && session != null)
                    _origin(
                      context,
                      labels,
                      list.last,
                      session,
                      film,
                      band,
                      strands.last,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _origin(
    BuildContext context,
    AppLocalizations labels,
    SessionCorrection oldest,
    PastSession session,
    bool film,
    double band,
    List<bool> strands,
  ) => _Row(
    key: const ValueKey('correction-origin'),
    band: band,
    first: false,
    strands: strands,
    episodes: oldest.episodesBefore ?? oldest.episodesAfter,
    film: film,
    head: labels.correctionsOriginally,
    day: _day(context, session.confirmedAt),
    people: peopleOf(
      labels,
      oldest.othersBefore ?? oldest.othersAfter,
      oldest.attendedBefore ?? oldest.attendedAfter,
    ),
  );

  String _day(BuildContext context, DateTime at) =>
      DateUtils.isSameDay(at.toLocal(), DateTime.now())
      ? AppLocalizations.of(context).historyToday.toLowerCase()
      : shortDay(context, at);
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.onRetry, required this.working});

  final VoidCallback onRetry;

  /// Reading again: the button stays, so that it keeps the focus.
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
              labels.correctionsUnavailable.toUpperCase(),
              semanticsLabel: labels.correctionsUnavailable,
              style: theme.textTheme.titleLarge,
            ),
          ),
          TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('corrections-retry'),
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

/// One state of the session: its episodes, who changed it and when, and who
/// was there, each with what it replaced struck through.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.band,
    required this.first,
    required this.strands,
    required this.episodes,
    required this.film,
    required this.head,
    required this.day,
    this.episodesBefore,
    this.people,
    this.peopleBefore,
  });

  final double band;

  /// Whether it is the top of the ribbon, cut in a V.
  final bool first;
  final List<bool> strands;
  final List<int> episodes;
  final List<int>? episodesBefore;
  final bool film;
  final String head;
  final String day;
  final String? people;
  final String? peopleBefore;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final before = film ? null : episodesBefore;
    final spokenEpisodes = film
        ? labels.sessionFilm
        : before == null
        ? labels.episodeNumbersSpoken(episodes)
        : labels.correctInsteadOf(
            labels.episodeNumbersSpoken(episodes),
            labels.episodeNumbersSpoken(before),
          );
    final spokenPeople = people == null
        ? null
        : peopleBefore == null || peopleBefore == people
        ? people
        : labels.correctInsteadOf(people!, peopleBefore!);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: palette.onSurfaceMuted,
    );
    return RibbonRow(
      band: band,
      starts: first,
      people: strands,
      child: Semantics(
        container: true,
        label: [
          head,
          day,
          spokenEpisodes,
          ?spokenPeople,
        ].join(labels.listSeparator),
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    (film
                            ? labels.sessionFilm
                            : labels.episodeNumbersKept(episodes))
                        .toUpperCase(),
                    textAlign: TextAlign.center,
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.3),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: palette.onAccent,
                      height: 1,
                    ),
                  ),
                  if (before != null)
                    Text(
                      labels.episodeNumbersKept(before).toUpperCase(),
                      textAlign: TextAlign.center,
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(maxScaleFactor: 1.3),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: palette.onAccent,
                        decoration: TextDecoration.lineThrough,
                        decorationColor: palette.onAccent,
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(width: ribbonGap(band)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: TiedSpacing.md),
                  Text(head, style: theme.textTheme.titleMedium),
                  Text(day, style: muted),
                  if (people != null) ...[
                    const SizedBox(height: TiedSpacing.sm),
                    Text.rich(
                      TextSpan(
                        text: people,
                        children: [
                          if (peopleBefore != null &&
                              peopleBefore != people) ...[
                            // The space is not struck through.
                            const TextSpan(text: ' '),
                            TextSpan(
                              text: peopleBefore,
                              style: muted?.copyWith(
                                decoration: TextDecoration.lineThrough,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
