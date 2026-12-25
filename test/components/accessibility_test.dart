import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/adaptive_shell.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/app/screens/placeholder_screen.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/components/availability_tag.dart';
import 'package:tied/components/big_form.dart';
import 'package:tied/components/member_avatars.dart';
import 'package:tied/components/state_views.dart';
import 'package:tied/components/title_row.dart';
import 'package:tied/data/catalog_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_choice_group.dart';
import 'package:tied/theme/tied_theme.dart';
import 'package:tied/theme/tied_tokens.dart';

import '../support/fonts.dart';
import '../support/touch.dart';

/// The rules of `docs/accessibility.md` on what every screen is made of.
/// A screen checks itself in its own test.

/// The phones, and what a browser on a computer reports: Material makes its
/// controls smaller there unless the theme says otherwise.
const _platforms = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
  TargetPlatform.macOS,
  TargetPlatform.windows,
});

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  AppLanguage language = AppLanguage.fr,
  AppearanceMode mode = AppearanceMode.noirEtBlanc,
  double textScale = 1,
  Size size = const Size(320, 2400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: language.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: TiedApp.localizationsDelegates,
      theme: buildTiedTheme(mode),
      themeAnimationDuration: Duration.zero,
      home: child,
    ),
  );
  await tester.pump();
}

/// Buttons side by side and one above the other with no space between them:
/// the worst case for two areas that would meet.
Widget _buttons(AppLocalizations labels) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    FilledButton(onPressed: () {}, child: Text(labels.loadErrorRetry)),
    OutlinedButton(onPressed: () {}, child: Text(labels.loadErrorRetry)),
    TextButton(onPressed: () {}, child: Text(labels.loadErrorRetry)),
    TextButton(onPressed: () {}, child: Text(labels.shellProfile)),
    Row(
      children: [
        for (final label in [labels.shellHome, labels.shellMyList])
          IconButton(
            tooltip: label,
            onPressed: () {},
            icon: const Icon(Icons.more_horiz),
          ),
      ],
    ),
  ],
);

Widget _page(Widget Function(BuildContext context) builder) => Scaffold(
  body: SingleChildScrollView(
    // Away from the edges, where the guidelines look at nothing.
    padding: const EdgeInsets.all(TiedSpacing.lg),
    child: Builder(builder: builder),
  ),
);

/// `textContrastGuideline` cannot judge these: it reads the colours from the
/// pixels, and letters of 12 px on a small ground have too few that carry the
/// full colour. It finds 2.9 where the pair is above 4.5 in every mode, which
/// `test/theme/contrast_test.dart` computes from the colours themselves.
const _tags = 'availability tags';

final Map<String, Widget> _subjects = {
  'buttons': _page((context) => _buttons(AppLocalizations.of(context))),
  'big form': _page((context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: BackLink(
            label: labels.shellBackLink(labels.shellRooms),
            semanticsLabel: labels.shellBackToRooms,
            onTap: () {},
          ),
        ),
        PageHeading(title: labels.shellProfile),
        BigHeading(labels.shellProfile),
        BigFieldLabel(labels.shellProfile),
        Semantics(label: labels.shellProfile, child: const TextField()),
        const SizedBox(height: TiedSpacing.md),
        FilledButton(
          style: bigButtonStyle(theme),
          onPressed: () {},
          child: Text(labels.loadErrorRetry),
        ),
        FilledButton(
          style: bigButtonStyle(theme, working: true),
          onPressed: null,
          child: ButtonStatus(labels.loadingLabel, done: true),
        ),
        FilledButton(
          style: bigButtonStyle(theme, working: true),
          onPressed: null,
          child: ButtonStatus(labels.loadingLabel),
        ),
      ],
    );
  }),
  'states': _page((context) {
    final labels = AppLocalizations.of(context);
    return Column(
      children: [
        StateCard(
          title: labels.loadErrorTitle,
          message: labels.errorOffline,
          actionLabel: labels.loadErrorRetry,
          onAction: () {},
        ),
        StateCard.empty(
          title: labels.shellMyList,
          actionLabel: labels.shellDiscover,
          onAction: () {},
        ),
        const LoadingSkeleton.rows(),
        const LoadingSkeleton.card(),
      ],
    );
  }),
  'choice group': _page((context) {
    final labels = AppLocalizations.of(context);
    return TiedChoiceGroup<int>(
      values: const [0, 1, 2],
      selected: 1,
      onSelected: (_) {},
      choiceOf: (i) => TiedChoice(
        key: ValueKey(i),
        name: '${labels.shellAppearance} $i',
        description: labels.shellProfile,
        semanticsLabel: '${labels.shellAppearance} $i',
      ),
      label: labels.shellAppearance,
      activeLabel: labels.shellHome,
      positionLabel: (index, count) => '$index / $count',
    );
  }),
  'rows and avatars': _page((context) {
    final labels = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TitleRow(title: 'Haikyu!!', detail: Text(labels.shellMyList)),
        MemberAvatarStack(
          members: [
            for (final kind in AvatarKind.values) (name: 'Phil', kind: kind),
          ],
          ringColor: Theme.of(context).colorScheme.surface,
          size: 44,
        ),
      ],
    );
  }),
  _tags: _page(
    (context) => Column(
      children: [
        for (final availability in OfferAvailability.values)
          AvailabilityTag(availability: availability),
      ],
    ),
  ),
  for (final profile in [true, false])
    profile ? 'shell on the profile' : 'shell': Builder(
      builder: (context) => AdaptiveShell(
        labels: AppLocalizations.of(context),
        destinations: AppDestination.values,
        current: profile ? null : AppDestination.home,
        profileCurrent: profile,
        profileInitial: 'P',
        onDestination: (_) {},
        onProfile: () {},
        child: const SizedBox(),
      ),
    ),
};

void main() {
  setUpAll(loadTiedFonts);

  for (final MapEntry(key: name, value: subject) in _subjects.entries) {
    for (final language in AppLanguage.values) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('$name, ${language.name}, text × ${scale.toInt()}: '
            'named, and 48 to touch', (tester) async {
          for (final width in [320.0, if (name.startsWith('shell')) 1280.0]) {
            await _pump(
              tester,
              subject,
              language: language,
              textScale: scale,
              size: Size(width, name.startsWith('shell') ? 800 : 2400),
            );
            expect(tester.takeException(), isNull);
            expect(touchProblems(tester), isEmpty, reason: 'at $width');
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          }
        }, variant: _platforms);
      }
    }

    if (name == _tags) continue;
    for (final mode in AppearanceMode.values) {
      testWidgets('$name, ${mode.id}: the text is readable', (tester) async {
        for (final width in [320.0, if (name.startsWith('shell')) 1280.0]) {
          await _pump(
            tester,
            subject,
            mode: mode,
            size: Size(width, name.startsWith('shell') ? 800 : 2400),
          );
          await expectLater(tester, meetsGuideline(textContrastGuideline));
        }
      });
    }
  }

  testWidgets('a button is drawn at the same size on every platform', (
    tester,
  ) async {
    await _pump(tester, _subjects['buttons']!);
    double drawn(Type type) => tester
        .getSize(
          find
              .descendant(
                of: find.byType(type),
                matching: find.byType(Material),
              )
              .first,
        )
        .height;
    expect(drawn(FilledButton), TiedSizes.button);
    expect(drawn(OutlinedButton), TiedSizes.button);
    expect(drawn(TextButton), TiedSizes.smallButton);
    expect(drawn(IconButton), TiedSizes.iconButton);
  }, variant: _platforms);

  group('a widget that is wrong on purpose fails', () {
    Future<void> fails(
      WidgetTester tester,
      Widget wrong,
      AccessibilityGuideline guideline,
    ) async {
      await _pump(tester, _page((_) => wrong));
      expect(await meetsGuideline(guideline).matchAsync(tester), isNotNull);
    }

    Widget small({double size = 40}) => Semantics(
      label: 'x',
      button: true,
      child: SizedBox.square(
        dimension: size,
        child: GestureDetector(onTap: () {}),
      ),
    );

    testWidgets(
      'a target without a name',
      (tester) => fails(
        tester,
        IconButton(onPressed: () {}, icon: const Icon(Icons.close)),
        labeledTapTargetGuideline,
      ),
    );
    testWidgets(
      '47 on Android',
      (tester) => fails(tester, small(size: 47), androidTapTargetGuideline),
    );
    testWidgets(
      '43 on iPhone',
      (tester) => fails(tester, small(size: 43), iOSTapTargetGuideline),
    );
    testWidgets(
      'dark text on a dark ground',
      (tester) => fails(
        tester,
        const Text('Haikyu!!', style: TextStyle(color: Color(0xFF333333))),
        textContrastGuideline,
      ),
    );
    testWidgets('a small area at the edge, and two that overlap', (
      tester,
    ) async {
      await _pump(
        tester,
        Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(left: 0, child: small()),
              Positioned(left: 60, child: small(size: 60)),
              Positioned(left: 100, child: small(size: 60)),
            ],
          ),
        ),
      );
      expect(touchProblems(tester), hasLength(2));
    });
  });
}
