import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/components/availability_tag.dart';
import 'package:tied/components/dashed_border.dart';
import 'package:tied/components/episode_range_label.dart';
import 'package:tied/components/member_avatars.dart';
import 'package:tied/components/state_views.dart';
import 'package:tied/components/title_row.dart';
import 'package:tied/data/catalog_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';

import '../support/fonts.dart';
import '../support/l10n.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  AppLanguage language = AppLanguage.fr,
  AppearanceMode mode = AppearanceMode.noirEtBlanc,
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    MaterialApp(
      locale: language.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: TiedApp.localizationsDelegates,
      theme: tiedTheme(mode),
      themeAnimationDuration: Duration.zero,
      home: Scaffold(
        body: SingleChildScrollView(
          child: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(loadTiedFonts);

  group('states', () {
    Widget view(AsyncValue<List<int>> value, {VoidCallback? onRetry}) =>
        AsyncStateView<List<int>>(
          value: value,
          onRetry: onRetry ?? () {},
          errorTitle: 'Failed title',
          isEmpty: (items) => items.isEmpty,
          empty: const StateCard.empty(title: 'Empty title'),
          builder: (items) => Text('content $items'),
        );

    testWidgets('loading is said once, in words', (tester) async {
      for (final (language, label) in [
        (AppLanguage.fr, 'Chargement'),
        (AppLanguage.en, 'Loading'),
      ]) {
        await _pump(tester, view(const AsyncLoading()), language: language);
        expect(find.byType(LoadingSkeleton), findsOneWidget);
        expect(find.bySemanticsLabel(label), findsOneWidget);
      }
      await _pump(tester, const LoadingSkeleton.card());
      expect(find.bySemanticsLabel('Chargement'), findsOneWidget);
    });

    testWidgets('an error shows its words and Retry calls back once, never '
        'the text of the error', (tester) async {
      var retries = 0;
      await _pump(
        tester,
        view(
          AsyncError(StateError('internal detail'), StackTrace.empty),
          onRetry: () => retries++,
        ),
      );
      expect(find.text('Failed title'), findsOneWidget);
      expect(find.textContaining('internal detail'), findsNothing);
      expect(retries, 0, reason: 'nothing is retried by itself');
      await tester.tap(find.text('Réessayer'));
      expect(retries, 1);
    });

    testWidgets('empty is dashed; content replaces it', (tester) async {
      await _pump(tester, view(const AsyncData([])));
      expect(find.text('Empty title'), findsOneWidget);
      expect(find.byType(DashedBorder), findsOneWidget);
      await _pump(tester, view(const AsyncData([1])));
      expect(find.text('content [1]'), findsOneWidget);
    });

    testWidgets('offline says so in both languages, with an optional retry', (
      tester,
    ) async {
      for (final (language, title) in [
        (AppLanguage.fr, 'Tu es hors ligne'),
        (AppLanguage.en, 'You’re offline'),
      ]) {
        await _pump(
          tester,
          StateCard.offline(labels: l10nOf(language), onRetry: () {}),
          language: language,
        );
        expect(find.text(title), findsOneWidget);
        expect(find.byType(FilledButton), findsOneWidget);
        expect(find.byType(DashedBorder), findsNothing);
      }
    });

    testWidgets('a state is announced when it replaces another', (
      tester,
    ) async {
      await _pump(tester, view(const AsyncData([])));
      final data = tester
          .getSemantics(find.bySemanticsLabel(RegExp('Empty title')))
          .getSemanticsData();
      expect(data.flagsCollection.isLiveRegion, isTrue);
    });
  });

  group('availability', () {
    for (final mode in AppearanceMode.values) {
      testWidgets('unknown and confirmed unavailable differ in shape and in '
          'words (${mode.name})', (tester) async {
        Future<(String, bool dashed, bool filled)> draw(
          OfferAvailability availability,
        ) async {
          await _pump(
            tester,
            AvailabilityTag(availability: availability),
            mode: mode,
          );
          final tag = find.byType(AvailabilityTag);
          final boxes = tester.widgetList<DecoratedBox>(
            find.descendant(of: tag, matching: find.byType(DecoratedBox)),
          );
          return (
            tester
                .widget<Text>(
                  find.descendant(of: tag, matching: find.byType(Text)),
                )
                .data!,
            find
                .descendant(of: tag, matching: find.byType(DashedBorder))
                .evaluate()
                .isNotEmpty,
            boxes.any((b) => (b.decoration as BoxDecoration).color != null),
          );
        }

        expect(await draw(OfferAvailability.unknown), (
          'Non renseigné',
          true,
          false,
        ));
        expect(await draw(OfferAvailability.confirmedUnavailable), (
          'Aucune offre',
          false,
          false,
        ));
        expect(await draw(OfferAvailability.available), (
          'Offre connue',
          false,
          true,
        ));
      });
    }

    testWidgets('a screen reader hears the words, in English too', (
      tester,
    ) async {
      for (final (availability, words) in [
        (OfferAvailability.unknown, 'Availability unknown'),
        (OfferAvailability.confirmedUnavailable, 'No offer'),
        (OfferAvailability.available, 'Known offer'),
      ]) {
        await _pump(
          tester,
          AvailabilityTag(availability: availability),
          language: AppLanguage.en,
        );
        expect(find.bySemanticsLabel(words), findsOneWidget);
      }
    });
  });

  group('episode range (cases of #1)', () {
    testWidgets('6–9, then 8–9; said "to" in English', (tester) async {
      for (final (episodes, fr, en, spoken) in [
        ({6, 7, 8, 9}, '6 à 9', '6–9', '6 to 9'),
        ({8, 9}, '8 à 9', '8–9', '8 to 9'),
        ({7, 9}, '7 et 9', '7 and 9', '7 and 9'),
        ({9}, '9', '9', '9'),
      ]) {
        await _pump(tester, EpisodeRangeLabel(episodes: episodes));
        expect(find.text(fr), findsOneWidget);
        await _pump(
          tester,
          EpisodeRangeLabel(episodes: episodes),
          language: AppLanguage.en,
        );
        expect(find.text(en), findsOneWidget);
        expect(find.bySemanticsLabel(spoken), findsOneWidget);
      }
    });
  });

  group('avatars', () {
    testWidgets('the viewer has a ring the others do not; an absent member '
        'is dashed', (tester) async {
      bool ringed(Finder avatar) => tester
          .widgetList<Container>(
            find.descendant(of: avatar, matching: find.byType(Container)),
          )
          .any((c) => (c.decoration as BoxDecoration?)?.border != null);

      await _pump(
        tester,
        const MemberAvatar(initial: 'P', kind: AvatarKind.viewer),
      );
      expect(ringed(find.byType(MemberAvatar)), isTrue);
      final viewerSize = tester.getSize(find.byType(MemberAvatar));

      await _pump(tester, const MemberAvatar(initial: 'L'));
      expect(ringed(find.byType(MemberAvatar)), isFalse);
      expect(tester.getSize(find.byType(MemberAvatar)), viewerSize);

      await _pump(
        tester,
        const MemberAvatar(initial: 'N', kind: AvatarKind.absent),
      );
      expect(find.byType(DashedBorder), findsOneWidget);
    });

    testWidgets('the list is one label that names the members', (tester) async {
      const members = <AvatarMember>[
        (name: 'Lina', kind: AvatarKind.member),
        (name: 'Noah', kind: AvatarKind.member),
        (name: 'Phil', kind: AvatarKind.viewer),
      ];
      await _pump(
        tester,
        const MemberAvatarStack(members: members, ringColor: Colors.black),
      );
      expect(
        find.bySemanticsLabel('Membres\u202f: Lina, Noah et Phil (toi)'),
        findsOneWidget,
      );
      expect(find.textContaining('+'), findsNothing);

      await _pump(
        tester,
        const MemberAvatarStack(
          members: [
            (name: 'Phil', kind: AvatarKind.viewer),
            (name: 'Lina', kind: AvatarKind.absent),
            (name: 'Noah', kind: AvatarKind.member),
            (name: 'Maya', kind: AvatarKind.member),
            (name: 'Tom', kind: AvatarKind.member),
          ],
          ringColor: Colors.black,
        ),
        language: AppLanguage.en,
      );
      expect(find.byType(MemberAvatar), findsNWidgets(3));
      expect(find.text('+2'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Members: Lina (absent), Noah, Phil (you), and 2 more',
        ),
        findsOneWidget,
        reason: 'the viewer is never among the members left out',
      );
    });

    testWidgets('the viewer comes last, on top, wherever the data puts them', (
      tester,
    ) async {
      await _pump(
        tester,
        const MemberAvatarStack(
          members: [
            (name: 'Phil', kind: AvatarKind.viewer),
            (name: 'Lina', kind: AvatarKind.member),
          ],
          ringColor: Colors.black,
        ),
      );
      final painted = tester.widgetList<MemberAvatar>(
        find.byType(MemberAvatar),
      );
      expect(painted.last.kind, AvatarKind.viewer);
      expect(
        tester.getTopLeft(find.text('P')).dx,
        greaterThan(tester.getTopLeft(find.text('L')).dx),
      );
    });

    testWidgets('a member without a name does not break the list', (
      tester,
    ) async {
      await _pump(
        tester,
        const MemberAvatarStack(
          members: [(name: '', kind: AvatarKind.member)],
          ringColor: Colors.black,
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a title with a tag stays readable in a room card at 320 wide '
      'with text twice as large', (tester) async {
    await _pump(
      tester,
      const Padding(
        padding: EdgeInsets.all(32),
        child: TitleRow(
          title: 'I Want to Eat Your Pancreas',
          trailing: AvailabilityTag(availability: OfferAvailability.unknown),
        ),
      ),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.text('I Want to Eat Your Pancreas')).width,
      greaterThan(150),
    );
  });

  for (final language in AppLanguage.values) {
    testWidgets('nothing overflows at 320 wide with text twice as large '
        '(${language.name})', (tester) async {
      final labels = l10nOf(language);
      await _pump(
        tester,
        Column(
          children: [
            const LoadingSkeleton.rows(),
            StateCard.offline(labels: labels, onRetry: () {}),
            StateCard.empty(
              title: labels.roomsEmptyTitle,
              message: labels.roomsEmptyBody,
            ),
            for (final availability in OfferAvailability.values)
              TitleRow(
                title: 'I Want to Eat Your Pancreas',
                detail: Text(labels.resumeEpisode(10)),
                trailing: AvailabilityTag(availability: availability),
              ),
          ],
        ),
        language: language,
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
