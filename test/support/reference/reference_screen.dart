import 'package:material_ui/material_ui.dart';

import 'package:tied/components/member_avatars.dart';
import 'package:tied/features/appearance/preview_widgets.dart';
import 'package:tied/theme/tied_theme.dart';
import 'package:tied/theme/tied_tokens.dart';

import 'reference_labels.dart';

/// The Home screen of the board "Reference screen in the seven modes",
/// drawn from fixtures. It exists to compare the seven modes on one layout:
/// it is not the real Home and nothing on it acts.
class ReferenceScreen extends StatelessWidget {
  const ReferenceScreen({super.key, required this.labels});

  final ReferenceLabels labels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExcludeFocus(
      child: Column(
        children: [
          Expanded(
            child: SafeArea(
              bottom: false,
              child: ListView(
                padding: const EdgeInsets.all(TiedSpacing.lg),
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('TIED', style: theme.textTheme.headlineMedium),
                      const MemberAvatar(
                        initial: 'P',
                        kind: AvatarKind.viewer,
                        size: 34,
                      ),
                    ],
                  ),
                  const SizedBox(height: TiedSpacing.lg),
                  _Hero(labels: labels),
                  const SizedBox(height: TiedSpacing.xl),
                  _SectionTitle(labels.alsoHeading),
                  const SizedBox(height: TiedSpacing.md),
                  _Tiles(labels: labels),
                  const SizedBox(height: TiedSpacing.xl),
                  _SectionTitle(labels.roomsHeading),
                  const SizedBox(height: TiedSpacing.md),
                  _RoomRow(
                    name: 'Nous deux',
                    subtitle: labels.roomSubtitles[0],
                    posters: const [
                      ReferencePosters.danDaDan,
                      ReferencePosters.eightySix,
                    ],
                    initials: const ['P', 'L'],
                    viewerIndex: 0,
                  ),
                  const SizedBox(height: TiedSpacing.sm),
                  _RoomRow(
                    name: 'Les Corbeaux',
                    subtitle: labels.roomSubtitles[1],
                    posters: const [
                      ReferencePosters.haikyu,
                      ReferencePosters.frieren,
                    ],
                    initials: const ['L', 'N', 'P'],
                    viewerIndex: 2,
                  ),
                ],
              ),
            ),
          ),
          _Destinations(labels: labels.destinations),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Text(
        text.toUpperCase(),
        style: Theme.of(context).textTheme.titleLarge,
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.labels});

  final ReferenceLabels labels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tied = TiedTheme.of(context);
    return Container(
      padding: const EdgeInsets.all(TiedSpacing.sm + 2),
      decoration: BoxDecoration(
        color: ReferencePosters.haikyu,
        borderRadius: BorderRadius.circular(TiedRadii.hero),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              TiedSpacing.sm,
              TiedSpacing.lg,
              TiedSpacing.sm,
              TiedSpacing.xl,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                labels.heroTitle.toUpperCase(),
                textScaler: TextScaler.noScaling,
                style: tied.poster.copyWith(
                  fontSize: 96,
                  color: ReferencePosters.ink,
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(TiedSpacing.md + 2),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(TiedRadii.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(labels.room.toUpperCase(), style: tied.overline),
                          Text(
                            labels.season,
                            style: theme.textTheme.titleMedium,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: TiedSpacing.sm),
                    MemberAvatarStack(
                      members: _members(const ['L', 'N', 'P'], viewer: 2),
                      ringColor: scheme.surface,
                    ),
                  ],
                ),
                const SizedBox(height: TiedSpacing.md),
                PreviewPill(label: labels.pill),
                const SizedBox(height: TiedSpacing.md),
                Text(labels.catchUp, style: theme.textTheme.bodyMedium),
                const SizedBox(height: TiedSpacing.md),
                Wrap(
                  spacing: TiedSpacing.sm,
                  runSpacing: TiedSpacing.sm,
                  children: [
                    FilledButton(
                      onPressed: () {},
                      child: Text(labels.primaryAction),
                    ),
                    OutlinedButton(
                      onPressed: () {},
                      child: Text(labels.secondaryAction),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Tiles extends StatelessWidget {
  const _Tiles({required this.labels});

  final ReferenceLabels labels;

  static const _titles = ['Frieren', 'Dan Da Dan', '86'];
  static const _names = ['Frieren', 'Dan Da Dan', '86 EIGHTY-SIX'];
  static const _colors = [
    ReferencePosters.frieren,
    ReferencePosters.danDaDan,
    ReferencePosters.eightySix,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tied = TiedTheme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(width: TiedSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 3 / 4,
                  child: Container(
                    padding: const EdgeInsets.all(TiedSpacing.sm + 2),
                    decoration: BoxDecoration(
                      color: _colors[i],
                      borderRadius: BorderRadius.circular(TiedRadii.card),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: TiedSpacing.sm - 1,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surface,
                            borderRadius: BorderRadius.circular(TiedSpacing.sm),
                          ),
                          child: Text(
                            labels.badges[i].toUpperCase(),
                            textScaler: TextScaler.noScaling,
                            style: tied.overline.copyWith(
                              color: scheme.onSurface,
                              fontSize: TiedTypeScale.muted,
                            ),
                          ),
                        ),
                        Text(
                          _titles[i].toUpperCase(),
                          textScaler: TextScaler.noScaling,
                          style: tied.poster.copyWith(
                            fontSize: 24,
                            color: ReferencePosters.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: TiedSpacing.sm),
                Text(_names[i], style: theme.textTheme.titleSmall),
                const SizedBox(height: TiedSpacing.xs),
                Text(labels.tileCaptions[i], style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _RoomRow extends StatelessWidget {
  const _RoomRow({
    required this.name,
    required this.subtitle,
    required this.posters,
    required this.initials,
    required this.viewerIndex,
  });

  final String name;
  final String subtitle;
  final List<Color> posters;
  final List<String> initials;
  final int viewerIndex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(TiedSpacing.sm + 2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(TiedRadii.card),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 60,
            height: 50,
            child: Stack(
              children: [
                for (var i = 0; i < posters.length; i++)
                  Positioned(
                    left: i * 24,
                    top: 0,
                    bottom: 0,
                    width: 36,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: posters[i],
                        borderRadius: BorderRadius.circular(TiedSpacing.sm),
                        border: Border.all(
                          color: scheme.surfaceContainer,
                          width: i == 0 ? 0 : 2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: TiedSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: theme.textTheme.titleMedium),
                Text(subtitle, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: TiedSpacing.sm),
          MemberAvatarStack(
            members: _members(initials, viewer: viewerIndex),
            ringColor: scheme.surfaceContainer,
          ),
        ],
      ),
    );
  }
}

/// The four destinations, the first one active: accent and an underline.
class _Destinations extends StatelessWidget {
  const _Destinations({required this.labels});

  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tied = TiedTheme.of(context);
    return Container(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(
                    minHeight: TiedSizes.button + TiedSpacing.sm,
                  ),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(
                    vertical: TiedSpacing.sm,
                    horizontal: TiedSpacing.xs,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: i == 0
                            ? scheme.primary
                            : scheme.surfaceContainer,
                        width: TiedSizes.focusRingWidth,
                      ),
                    ),
                  ),
                  child: Text(
                    labels[i].toUpperCase(),
                    textAlign: TextAlign.center,
                    style: tied.overline.copyWith(
                      fontSize: 16,
                      color: i == 0 ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

List<AvatarMember> _members(List<String> initials, {required int viewer}) => [
  for (final (i, initial) in initials.indexed)
    (name: initial, kind: i == viewer ? AvatarKind.viewer : AvatarKind.member),
];
