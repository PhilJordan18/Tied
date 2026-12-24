import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink, PageHeading;
import '../../components/dashed_border.dart';
import '../../components/state_views.dart';
import '../../data/catalog_repository.dart' show TitleKind;
import '../../data/repository_providers.dart';
import '../../data/work_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import 'work_provider.dart';

/// The page of a title (#34): one ribbon per work, one fold per season or
/// part. What Tied does not know is written as unknown, never left out.
class TitleScreen extends ConsumerStatefulWidget {
  const TitleScreen({
    super.key,
    required this.workId,
    required this.onSearch,
    required this.onWork,
    required this.onSignIn,
  });

  final String workId;
  final VoidCallback onSearch;

  /// A related work was chosen.
  final ValueChanged<String> onWork;
  final VoidCallback onSignIn;

  @override
  ConsumerState<TitleScreen> createState() => _TitleScreenState();
}

class _TitleScreenState extends ConsumerState<TitleScreen> {
  @override
  void initState() {
    super.initState();
    // An airing work is read again from the source in the background: the
    // stored one shows at once, and a failure changes nothing on screen.
    ref.read(titleImportRepositoryProvider).refresh(widget.workId).then((_) {
      if (mounted) ref.invalidate(workProvider(widget.workId));
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final work = ref.watch(workProvider(widget.workId));
    final back = BackLink(
      label: labels.shellBackLink(labels.titleBack),
      semanticsLabel: labels.titleBackSpoken,
      color: TiedTheme.of(context).palette.onAccent,
      onTap: widget.onSearch,
    );
    // A refresh keeps the page on screen until the new read arrives.
    final loaded = work.value;
    if (loaded != null) {
      return _Page(work: loaded, back: back, onWork: widget.onWork);
    }
    return ListView(
      children: [
        _Top(back: back),
        Padding(
          padding: const EdgeInsets.all(TiedSpacing.lg),
          child: AsyncStateView<Work>(
            value: work,
            onRetry: () => ref.invalidate(workProvider(widget.workId)),
            onSignIn: widget.onSignIn,
            leaveLabel: labels.titleBackSpoken,
            onLeave: widget.onSearch,
            errorTitle: labels.loadErrorTitle,
            builder: (_) => const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }
}

/// The accent band at the top, with the back control and, once the work is
/// known, its tile crossing a ribbon.
class _Top extends StatelessWidget {
  const _Top({required this.back, this.work});

  final Widget back;
  final Work? work;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final work = this.work;
    return ColoredBox(
      color: palette.accent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          TiedSpacing.sm,
          TiedSpacing.sm,
          TiedSpacing.sm,
          TiedSpacing.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            back,
            if (work != null)
              Stack(
                alignment: Alignment.center,
                children: [
                  Container(height: 48, color: palette.background),
                  _PosterTile(work: work),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// No image is loaded (#34, question 1): a plain tile with the title on it.
class _PosterTile extends StatelessWidget {
  const _PosterTile({required this.work});

  final Work work;

  @override
  Widget build(BuildContext context) {
    final language = Localizations.localeOf(context).languageCode;
    final name =
        work.titles.shown(language) ??
        AppLocalizations.of(context).titleUnknown;
    // A steady colour per work, dark enough for white text.
    final hue = (work.id.hashCode % 360).abs().toDouble();
    return ExcludeSemantics(
      child: Container(
        width: 100,
        height: 150,
        padding: const EdgeInsets.all(TiedSpacing.sm),
        decoration: BoxDecoration(
          color: HSLColor.fromAHSL(1, hue, 0.45, 0.28).toColor(),
          borderRadius: BorderRadius.circular(TiedRadii.control),
        ),
        child: Text(
          name.toUpperCase(),
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          textScaler: TextScaler.noScaling,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            color: TiedTheme.of(context).palette.onSurface,
            height: 1,
          ),
        ),
      ),
    );
  }
}

/// From this width the page shows two columns.
const double _twoColumns = 720;

class _Page extends StatelessWidget {
  const _Page({required this.work, required this.back, required this.onWork});

  final Work work;
  final Widget back;
  final ValueChanged<String> onWork;

  @override
  Widget build(BuildContext context) {
    final content = _Content(work: work, onWork: onWork);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Large text counts as a narrower window, as in the shell.
        final scale = MediaQuery.textScalerOf(context).scale(1);
        if (constraints.maxWidth / (scale < 1 ? 1 : scale) < _twoColumns) {
          return ListView(
            children: [
              _Top(back: back, work: work),
              content,
            ],
          );
        }
        // Wide: the tile on the left, the structure on the right.
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: _Top(back: back, work: work),
              ),
            ),
            Expanded(flex: 2, child: ListView(children: [content])),
          ],
        );
      },
    );
  }
}

class _Content extends StatelessWidget {
  const _Content({required this.work, required this.onWork});

  final Work work;
  final ValueChanged<String> onWork;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final language = Localizations.localeOf(context).languageCode;
    final name = work.titles.shown(language) ?? labels.titleUnknown;
    final original = work.titles.original(language);
    final kind = work.kind == TitleKind.film
        ? labels.searchFilm
        : labels.searchSeries;
    final year = work.year;
    final numbered = [
      for (final segment in work.segments)
        if (!segment.isSpecials) segment,
    ];
    final specials = work.segments.where((s) => s.isSpecials).firstOrNull;
    const gap = SizedBox(height: TiedSpacing.sm);
    return Padding(
      padding: const EdgeInsets.all(TiedSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeading(title: name),
          if (original != null)
            Text(
              original,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: palette.onSurfaceMuted,
              ),
            ),
          Text(
            year == null ? kind : labels.searchRowLine(kind, '$year'),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: TiedSpacing.lg),
          if (work.kind == TitleKind.film)
            _Ribbon(index: 0, label: labels.searchFilm)
          else
            for (final (i, segment) in numbered.indexed) ...[
              _Fold(
                index: i,
                segment: segment,
                first: _firstNumber(numbered, segment),
              ),
              gap,
            ],
          const SizedBox(height: TiedSpacing.md),
          for (final relation in _ordered(work.relations)) ...[
            _RelationCard(relation: relation, onWork: onWork),
            gap,
          ],
          if (!work.relations.any(
            (r) => r.type == RelationType.sequel && r.fromThisWork,
          )) ...[
            _Unknown(
              label: labels.titleRelationSequel,
              value: labels.titleSequelUnknown,
            ),
            gap,
          ],
          if (work.kind != TitleKind.film)
            _Unknown(
              label: labels.titleSpecials,
              value: specials == null || specials.episodeCount == 0
                  ? labels.titleSpecialsUnknown
                  : labels.titleSpecialsCount(specials.episodeCount),
            ),
        ],
      ),
    );
  }

  /// Numbers run on across the parts of a season (#31): part 2 of a season
  /// starts after the episodes of part 1.
  static int _firstNumber(List<WorkSegment> segments, WorkSegment segment) =>
      1 +
      segments
          .takeWhile((s) => s != segment)
          .where((s) => s.seasonNumber == segment.seasonNumber)
          .fold(0, (sum, s) => sum + s.episodeCount);

  /// One group per type, in the order of #31; within a type, what comes
  /// before this work first.
  static List<WorkRelation> _ordered(List<WorkRelation> relations) => [
    for (final type in RelationType.values) ...[
      for (final r in relations)
        if (r.type == type && !r.fromThisWork) r,
      for (final r in relations)
        if (r.type == type && r.fromThisWork) r,
    ],
  ];
}

/// The white band of a season, rounded on alternate sides so that the
/// folds read as one ribbon.
class _Ribbon extends StatelessWidget {
  const _Ribbon({required this.index, required this.label, this.trailing});

  final int index;
  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final theme = Theme.of(context);
    const round = Radius.circular(28);
    final style = theme.textTheme.titleLarge?.copyWith(
      color: palette.background,
    );
    return Container(
      decoration: BoxDecoration(
        color: palette.onSurface,
        borderRadius: index.isEven
            ? const BorderRadius.horizontal(right: round)
            : const BorderRadius.horizontal(left: round),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: TiedSpacing.xl,
        vertical: TiedSpacing.md,
      ),
      child: DefaultTextStyle.merge(
        style: theme.textTheme.bodyMedium?.copyWith(color: palette.background),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: TiedSpacing.md,
          children: [
            Text(label.toUpperCase(), semanticsLabel: label, style: style),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// A season or a part: a button that opens on its episode numbers.
class _Fold extends StatefulWidget {
  const _Fold({
    required this.index,
    required this.segment,
    required this.first,
  });

  final int index;
  final WorkSegment segment;
  final int first;

  @override
  State<_Fold> createState() => _FoldState();
}

class _FoldState extends State<_Fold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final segment = widget.segment;
    final name = segment.partNumber == null
        ? labels.titleSeason(segment.seasonNumber)
        : labels.titleSeasonPart(segment.seasonNumber, segment.partNumber!);
    final count = segment.episodeCount;
    final last = widget.first + count - 1;
    final (range, spoken) = count == 0
        ? (labels.titleCountUnknown, labels.titleFoldUnknownSpoken(name))
        : (
            labels.episodeSpan(widget.first, last),
            widget.first == last
                ? labels.titleFoldSpokenOne(name, last)
                : labels.titleFoldSpoken(
                    name,
                    labels.episodeRangeSpoken(widget.first, last),
                  ),
          );
    final ribbon = _Ribbon(
      index: widget.index,
      label: name,
      trailing: Text(
        range,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: TiedTheme.of(context).palette.background,
        ),
      ),
    );
    if (count == 0) {
      return Semantics(label: spoken, excludeSemantics: true, child: ribbon);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TiedFocusRing(
          radius: 28,
          child: Semantics(
            button: true,
            expanded: _open,
            label: spoken,
            excludeSemantics: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('fold-${segment.id}'),
                onTap: () => setState(() => _open = !_open),
                child: ribbon,
              ),
            ),
          ),
        ),
        // Built only when open: a long season costs nothing while closed.
        if (_open) _Numbers(segment: segment, spoken: spoken),
      ],
    );
  }
}

class _Numbers extends ConsumerWidget {
  const _Numbers({required this.segment, required this.spoken});

  final WorkSegment segment;

  /// The fold's own words: the numbers are read as its list.
  final String spoken;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final numbers = ref.watch(episodeNumbersProvider(segment));
    return Padding(
      padding: const EdgeInsets.all(TiedSpacing.md),
      child: numbers.when(
        skipLoadingOnRefresh: false,
        loading: () => const LoadingSkeleton.rows(count: 1),
        error: (error, _) => StateCard(
          title: labels.loadErrorTitle,
          message: failureText(labels, error),
          actionLabel: labels.loadErrorRetry,
          onAction: () => ref.invalidate(episodeNumbersProvider(segment)),
        ),
        data: (list) => Semantics(
          container: true,
          explicitChildNodes: true,
          label: spoken,
          child: Wrap(
            spacing: TiedSpacing.xs,
            runSpacing: TiedSpacing.xs,
            children: [
              for (final n in list)
                SizedBox(
                  width: TiedSizes.episodeCell,
                  height: TiedSizes.episodeCell,
                  // Large text shrinks to the cell instead of spilling over.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      n?.toString() ?? labels.titleEpisodeNoNumber,
                      semanticsLabel: n == null
                          ? labels.titleEpisodeNumberUnknown
                          : labels.titleEpisode(n),
                      style: Theme.of(context).textTheme.bodyLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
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

/// A verified relation: the type over the other work's name, opening it.
class _RelationCard extends StatelessWidget {
  const _RelationCard({required this.relation, required this.onWork});

  final WorkRelation relation;
  final ValueChanged<String> onWork;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final palette = TiedTheme.of(context).palette;
    final theme = Theme.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final forward = relation.fromThisWork;
    final type = switch (relation.type) {
      RelationType.sequel =>
        forward ? labels.titleRelationSequel : labels.titleRelationPrequel,
      RelationType.sideStory =>
        forward ? labels.titleRelationSideStory : labels.titleRelationMainStory,
      RelationType.recapFilm =>
        forward ? labels.titleRelationRecapFilm : labels.titleRelationRecapped,
      RelationType.alternativeVersion => labels.titleRelationAlternative,
      RelationType.spinOff =>
        forward ? labels.titleRelationSpinOff : labels.titleRelationOrigin,
    };
    final name = relation.titles.shown(language) ?? labels.titleUnknown;
    return TiedFocusRing(
      child: Semantics(
        button: true,
        label: '$type, $name',
        excludeSemantics: true,
        child: Material(
          color: palette.onSurfaceMuted,
          child: InkWell(
            key: ValueKey('relation-${relation.workId}'),
            onTap: () => onWork(relation.workId),
            child: Padding(
              padding: const EdgeInsets.all(TiedSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    type,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.background,
                    ),
                  ),
                  Text(
                    name.toUpperCase(),
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: palette.background,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What Tied does not know, in the dashed shape of the unknown.
class _Unknown extends StatelessWidget {
  const _Unknown({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final theme = Theme.of(context);
    return MergeSemantics(
      child: DashedBorder(
        color: palette.onSurfaceMuted,
        radius: TiedRadii.control,
        child: Padding(
          padding: const EdgeInsets.all(TiedSpacing.lg),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: TiedSpacing.md,
            children: [
              Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                value,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: palette.onSurfaceMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
