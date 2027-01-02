import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink;
import '../../components/large_title.dart';
import '../../components/state_views.dart';
import '../../data/catalog_repository.dart' show TitleKind;
import '../../data/solo_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../title/fold_ribbon.dart';
import '../title/work_provider.dart';
import 'solo_provider.dart';
import 'start_again_sheet.dart';

/// "Mes visionnages" (#53): the person's own viewings of a title, the latest
/// on top. Nobody else reads them, and nobody else is named.
class ViewingsScreen extends ConsumerWidget {
  const ViewingsScreen({
    super.key,
    required this.workId,
    required this.onTitle,
    required this.onResume,
    required this.onStartAgain,
    required this.onSignIn,
  });

  final String workId;
  final VoidCallback onTitle;

  /// Goes on with the viewing alone under way.
  final VoidCallback onResume;
  final VoidCallback onStartAgain;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final palette = TiedTheme.of(context).palette;
    final work = ref.watch(workProvider(workId));
    final read = ref.watch(soloProvider(workId));
    final name =
        work.value?.titles.shown(
          Localizations.localeOf(context).languageCode,
        ) ??
        labels.titleUnknown;
    // Both are needed: a film is not counted in episodes.
    final solo = work.hasValue ? read.value : null;
    final film = work.value?.kind == TitleKind.film;

    Future<void> startAgain(SoloView solo) async {
      if (leavesUnfinished(solo)) {
        final again = await askToStartAgain(context, title: name, solo: solo);
        if (again == null || !context.mounted) return;
        if (!again) return onResume();
        ref.read(startAgainAskedProvider).answered(workId);
      }
      onStartAgain();
    }

    final back = Padding(
      padding: const EdgeInsets.all(TiedSpacing.sm),
      child: Align(
        alignment: Alignment.topLeft,
        child: BackLink(
          label: labels.shellBackLink(name),
          semanticsLabel: labels.soloBack(name),
          color: palette.onAccent,
          onTap: onTitle,
        ),
      ),
    );
    Widget heading(double room) => LargeTitle(
      labels.viewingsTitle,
      room: room,
      style: Theme.of(context).textTheme.headlineLarge
          ?.copyWith(color: palette.onAccent),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final wide =
            constraints.maxWidth / (scale < 1 ? 1 : scale) >= foldColumns;
        final entry = wide ? FoldSide.left : FoldSide.right;
        final rows = <Widget>[
          if (solo == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                foldEdge,
                TiedSpacing.lg,
                foldEdge,
                foldEdge,
              ),
              child: AsyncStateView<Object>(
                value: work.hasError ? work : read,
                onRetry: () => ref
                  ..invalidate(workProvider(workId))
                  ..invalidate(soloProvider(workId)),
                onSignIn: onSignIn,
                leaveLabel: labels.soloBack(name),
                onLeave: onTitle,
                errorTitle: labels.viewingsUnavailable,
                builder: (_) => const LoadingSkeleton.rows(count: 2),
              ),
            )
          else if (solo.viewings.isEmpty)
            Padding(
              padding: const EdgeInsets.all(foldEdge),
              child: StateCard.empty(title: labels.viewingsNone),
            )
          else
            for (final (i, viewing) in solo.viewings.indexed)
              _Row(
                viewing: viewing,
                count: film
                    ? labels.soloSeen
                    : labels.countOfTotal(
                        solo.countedFor(viewing).length,
                        solo.episodes.length,
                      ),
                // Alone, it can be resumed; in a room, the latest may go on.
                since:
                    solo.countedFor(viewing).length < solo.episodes.length &&
                    (viewing == solo.alone || (i == 0 && viewing.room != null)),
                missed: [
                  for (final e in solo.episodes)
                    if (viewing.missed.contains(e.id)) e.ordinal,
                ],
                above: i > 0
                    ? (i.isOdd ? entry.other : entry)
                    : wide
                    ? null
                    : entry,
                below: i == solo.viewings.length - 1
                    ? null
                    : (i.isEven ? entry.other : entry),
                lead: wide && i == 0 ? constraints.maxWidth / 3 : null,
              ),
        ];
        final action = solo == null || solo.viewings.isEmpty
            ? null
            : TiedFocusRing(
                child: solo.finished
                    ? FilledButton(
                        key: const ValueKey('start-again'),
                        onPressed: () => startAgain(solo),
                        child: Text(labels.startAgain),
                      )
                    : OutlinedButton(
                        key: const ValueKey('start-again'),
                        onPressed: () => startAgain(solo),
                        child: Text(labels.startAgain),
                      ),
              );
        final foot = action == null
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(foldEdge, 14, foldEdge, 18),
                child: SizedBox(width: double.infinity, child: action),
              );
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ColoredBox(
                  color: palette.accent,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      back,
                      Padding(
                        padding: const EdgeInsets.all(foldEdge),
                        child: heading(constraints.maxWidth / 3 - 2 * foldEdge),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Column(
                  children: [
                    Expanded(
                      child: ListView(
                        // Nothing in it takes the focus: the keys scroll it.
                        primary: true,
                        // The ribbon comes from under the heading.
                        clipBehavior: Clip.none,
                        padding: const EdgeInsets.only(top: 96),
                        children: rows,
                      ),
                    ),
                    ?foot,
                  ],
                ),
              ),
            ],
          );
        }
        return Column(
          children: [
            Expanded(
              child: ListView(
                children: [
                  ColoredBox(
                    color: palette.accent,
                    child: _Beside(
                      ribbon: palette.background,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          back,
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              foldEdge,
                              TiedSpacing.sm,
                              TiedSpacing.md,
                              TiedSpacing.xl,
                            ),
                            child: heading(
                              constraints.maxWidth -
                                  2 * foldEdge -
                                  foldBand -
                                  TiedSpacing.md,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (solo != null && solo.viewings.isNotEmpty)
                    _Beside(
                      ribbon: palette.accent,
                      child: const SizedBox(height: 44),
                    ),
                  ...rows,
                ],
              ),
            ),
            ?foot,
          ],
        );
      },
    );
  }
}

/// [child] with the ribbon coming down on its right.
class _Beside extends StatelessWidget {
  const _Beside({required this.ribbon, required this.child});

  final Color ribbon;
  final Widget child;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: child),
        SizedBox(
          width: foldBand,
          child: ColoredBox(color: ribbon),
        ),
        const SizedBox(width: foldEdge),
      ],
    ),
  );
}

/// One viewing: its number and count on the ribbon, then where and when.
class _Row extends StatelessWidget {
  const _Row({
    required this.viewing,
    required this.count,
    required this.since,
    required this.missed,
    required this.above,
    required this.below,
    required this.lead,
  });

  final OwnViewing viewing;
  final String count;
  final bool since;

  /// Places in the whole title.
  final List<int> missed;

  /// The side of the turn of the ribbon above this row and below it, if any.
  final FoldSide? above;
  final FoldSide? below;

  /// How far the ribbon comes from on the left, in a wide window.
  final double? lead;

  String _when(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final dates = MaterialLocalizations.of(context);
    final first = viewing.first.toLocal(), last = viewing.last.toLocal();
    if (since) {
      return labels.viewingSince(
        first.year == DateTime.now().year
            ? dates.formatShortMonthDay(first)
            : dates.formatShortDate(first),
      );
    }
    if (DateUtils.isSameDay(first, last)) return dates.formatShortDate(last);
    return labels.viewingSpan(
      first.year == last.year
          ? dates.formatShortMonthDay(first)
          : dates.formatShortDate(first),
      dates.formatShortDate(last),
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final below = this.below;
    final strong = theme.textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w700,
    );
    final details = Padding(
      padding: const EdgeInsets.fromLTRB(
        TiedSpacing.xl,
        TiedSpacing.md,
        TiedSpacing.xl,
        TiedSpacing.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            viewing.alone
                ? labels.viewingAlone
                : viewing.room ?? labels.viewingRoomLeft,
            style: strong,
          ),
          Text(
            _when(context),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: palette.onSurfaceMuted,
            ),
          ),
          if (missed.isNotEmpty)
            Text(
              labels.deleteToCatchUp(
                missed.length,
                labels.episodeNumbers(missed),
              ),
              semanticsLabel: labels.deleteToCatchUp(
                missed.length,
                labels.episodeNumbersSpoken(missed),
              ),
              style: theme.textTheme.bodyMedium,
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Read in one go: the number, the count, the place, the dates.
        MergeSemantics(
          key: ValueKey('viewing-${viewing.number}'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FoldBand(
                label: labels.viewingNumber(viewing.number),
                trailing: Text(
                  count,
                  style: strong?.copyWith(color: palette.onAccent),
                ),
                top: below,
                bottom: above,
                flushLeft: lead != null,
                lead: switch (lead) {
                  final width? => (
                    widget: ColoredBox(color: palette.background),
                    width: width,
                  ),
                  null => null,
                },
              ),
              Stack(
                children: [
                  if (below != null)
                    Positioned.fill(child: FoldStrip(side: below)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: foldEdge)
                        .add(
                          below == null
                              ? EdgeInsets.zero
                              : below.inset(foldBand),
                        ),
                    child: details,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (below != null) FoldConnector(side: below),
      ],
    );
  }
}
