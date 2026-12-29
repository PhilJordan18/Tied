import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/adaptive_shell.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/app/shell_strings.dart';
import 'package:tied/features/my_list/my_list_screen.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_focus_ring.dart';
import 'package:tied/theme/tied_tokens.dart';

import '../support/fonts.dart';
import '../support/l10n.dart';
import 'support.dart';

const _ids = ['home', 'rooms', 'discover', 'myList'];

Border _barCue(WidgetTester tester, String id) =>
    ((tester
                    .widget<Container>(
                      find.byKey(ValueKey('nav-indicator-$id')),
                    )
                    .decoration!
                as BoxDecoration)
            .border!
        as Border);

bool _ringOn(WidgetTester tester, String id) => tester
    .widget<TiedFocusRingBox>(
      find.ancestor(of: nav(id), matching: find.byType(TiedFocusRingBox)).first,
    )
    .visible;

bool _ringInside(WidgetTester tester, String id) => tester
    .widget<TiedFocusRingBox>(
      find.ancestor(of: nav(id), matching: find.byType(TiedFocusRingBox)).first,
    )
    .inside;

/// The four destinations: what comes back when none is hidden (#175).
Future<void> _pumpAll(
  WidgetTester tester, {
  required AppLanguage language,
  Size size = const Size(390, 844),
  double textScale = 1,
  String location = '/',
  AppearanceMode? stored,
}) => pumpApp(
  tester,
  language: language,
  size: size,
  textScale: textScale,
  location: location,
  stored: stored,
  destinations: AppDestination.values,
);

Future<void> _tab(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
}

Future<void> _tabTo(WidgetTester tester, String label) async {
  for (var i = 0; focusedLabel() != label; i++) {
    expect(i, lessThan(40), reason: '$label is out of reach');
    await _tab(tester);
  }
}

void main() {
  setUpAll(loadTiedFonts);

  group('layout by width', () {
    for (final (width, usesRail) in [
      (320.0, false),
      (390.0, false),
      (720.0, false),
      (839.0, false),
      (840.0, true),
      (1280.0, true),
    ]) {
      testWidgets('$width wide: ${usesRail ? 'rail' : 'bottom bar'}', (
        tester,
      ) async {
        await _pumpAll(
          tester,
          language: AppLanguage.fr,
          size: Size(width, 800),
        );
        expect(tester.takeException(), isNull);
        expect(rail, usesRail ? findsOneWidget : findsNothing);
        expect(bar, usesRail ? findsNothing : findsOneWidget);
        for (final id in [..._ids, 'profile']) {
          expect(nav(id), findsOneWidget, reason: id);
        }
      });
    }

    testWidgets('the bar is at the bottom and the rail on the left', (
      tester,
    ) async {
      await _pumpAll(tester, language: AppLanguage.fr);
      expect(tester.getRect(bar).bottom, 844);
      expect(tester.getRect(bar).width, 390);

      await _pumpAll(
        tester,
        language: AppLanguage.fr,
        size: const Size(1280, 800),
      );
      expect(tester.getRect(rail).left, 0);
      expect(tester.getRect(rail).width, AdaptiveShell.railWidth);
      expect(tester.getRect(rail).height, 800);
    });

    testWidgets('large text falls back to the bar, on both sides of 840', (
      tester,
    ) async {
      await _pumpAll(
        tester,
        language: AppLanguage.fr,
        size: const Size(1679, 900),
        textScale: 2,
      );
      expect(bar, findsOneWidget);

      await _pumpAll(
        tester,
        language: AppLanguage.fr,
        size: const Size(1680, 900),
        textScale: 2,
      );
      expect(rail, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'from 1200 the avatar carries its label and content is capped',
      (tester) async {
        await _pumpAll(
          tester,
          language: AppLanguage.fr,
          size: const Size(1199, 800),
        );
        expect(find.text('Profil et réglages'), findsNothing);

        await _pumpAll(
          tester,
          language: AppLanguage.fr,
          size: const Size(1280, 800),
        );
        expect(find.text('Profil et réglages'), findsOneWidget);

        await _pumpAll(
          tester,
          language: AppLanguage.fr,
          size: const Size(2000, 800),
        );
        expect(tester.getRect(rail).left, (2000 - 1440) / 2);
      },
    );

    testWidgets('between 600 and 839 the content is centred', (tester) async {
      await _pumpAll(
        tester,
        language: AppLanguage.fr,
        location: '/my-list',
        size: const Size(720, 800),
      );
      final page = tester.getRect(find.byType(MyListScreen));
      expect((page.left, page.width), ((720 - 600) / 2, 600.0));
    });
  });

  group('current place', () {
    testWidgets('bottom bar: a bar under the label, and the selected state', (
      tester,
    ) async {
      await _pumpAll(tester, language: AppLanguage.fr, location: '/rooms');
      for (final id in _ids) {
        final cue = _barCue(tester, id).bottom;
        expect(cue.width, 3, reason: 'same width, so labels do not move');
        expect(
          cue.color.a,
          id == 'rooms' ? 1 : 0,
          reason: 'only the current destination has a visible bar: $id',
        );
        expect(isSelected(tester, id), id == 'rooms', reason: id);
      }
      expect(isSelected(tester, 'profile'), isFalse);
    });

    testWidgets('rail: a filled row, and the selected state', (tester) async {
      await _pumpAll(
        tester,
        language: AppLanguage.fr,
        location: '/discover',
        size: const Size(1280, 800),
      );
      final scheme = Theme.of(tester.element(rail)).colorScheme;
      for (final id in _ids) {
        expect(
          tester.widget<Material>(nav(id)).color,
          id == 'discover' ? scheme.primary : TiedColors.none,
          reason: id,
        );
        expect(isSelected(tester, id), id == 'discover', reason: id);
      }
    });

    testWidgets('the cue does not depend on colour in Noir et blanc either', (
      tester,
    ) async {
      await _pumpAll(
        tester,
        language: AppLanguage.fr,
        stored: AppearanceMode.noirEtBlanc,
      );
      expect(_barCue(tester, 'home').bottom.color.a, 1);
      expect(_barCue(tester, 'rooms').bottom.color.a, 0);
    });

    testWidgets('on the profile pages the avatar has a ring and is selected', (
      tester,
    ) async {
      Border ring() =>
          (tester
                          .widget<Container>(
                            find.byKey(const ValueKey('nav-profile-ring')),
                          )
                          .decoration!
                      as BoxDecoration)
                  .border!
              as Border;

      await _pumpAll(tester, language: AppLanguage.fr);
      expect(ring().top.color.a, 0);
      expect(ring().top.width, 2);
      expect(isSelected(tester, 'profile'), isFalse);

      await tester.tap(nav('profile'));
      await tester.pumpAndSettle();
      expect(location(tester), '/me');
      final scheme = Theme.of(tester.element(bar)).colorScheme;
      expect(ring().top.color, scheme.outline);
      expect(ring().top.width, 2);
      expect(isSelected(tester, 'profile'), isTrue);
      for (final id in _ids) {
        expect(isSelected(tester, id), isFalse, reason: id);
        expect(_barCue(tester, id).bottom.color.a, 0, reason: id);
      }

      await _pumpAll(
        tester,
        language: AppLanguage.fr,
        location: '/me/appearance',
        size: const Size(390, 1600),
      );
      expect(isSelected(tester, 'profile'), isTrue);
    });

    testWidgets('names for assistive technology, in French and English', (
      tester,
    ) async {
      for (final language in AppLanguage.values) {
        final labels = l10nOf(language);
        await _pumpAll(tester, language: language);
        for (final destination in AppDestination.values) {
          final data = semanticsOf(tester, destination.name);
          expect(data.label, labels.destination(destination));
          expect(data.flagsCollection.isButton, isTrue);
        }
        expect(
          semanticsOf(tester, 'profile').label,
          labels.shellProfileAndSettings,
        );
        expect(find.bySemanticsLabel(labels.shellNavigation), findsOneWidget);
      }
    });
  });

  group('moving between destinations', () {
    testWidgets('each destination opens its page and its URL', (tester) async {
      await _pumpAll(tester, language: AppLanguage.en);
      for (final (id, path, title) in [
        ('rooms', '/rooms', 'Rooms'),
        ('discover', '/discover', 'Search for a title'),
        ('myList', '/my-list', 'My list'),
        ('home', '/', 'Home'),
      ]) {
        await tester.tap(nav(id));
        await tester.pumpAndSettle();
        expect(location(tester), path);
        expect(heading(tester), title);
      }
    });

    testWidgets('a branch keeps its page while another one is shown', (
      tester,
    ) async {
      await _pumpAll(
        tester,
        language: AppLanguage.fr,
        location: '/me/appearance',
        size: const Size(390, 1600),
      );
      await tester.tap(nav('rooms'));
      await tester.pumpAndSettle();
      expect(location(tester), '/rooms');

      await tester.tap(nav('profile'));
      await tester.pumpAndSettle();
      expect(location(tester), '/me/appearance');

      // Choosing the current place again returns to its first page.
      await tester.tap(nav('profile'));
      await tester.pumpAndSettle();
      expect(location(tester), '/me');
    });
  });

  group('resize', () {
    testWidgets('the destination and the branch state survive, both ways', (
      tester,
    ) async {
      await _pumpAll(
        tester,
        language: AppLanguage.fr,
        location: '/me/appearance',
        size: const Size(390, 1600),
      );
      await tester.tap(nav('discover'));
      await tester.pumpAndSettle();

      setWindow(tester, const Size(1280, 1600));
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);
      expect(location(tester), '/discover');
      expect(heading(tester), 'Chercher un titre');
      expect(isSelected(tester, 'discover'), isTrue);

      await tester.tap(nav('profile'));
      await tester.pumpAndSettle();
      expect(location(tester), '/me/appearance');

      setWindow(tester, const Size(390, 1600));
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
      expect(location(tester), '/me/appearance');
      expect(isSelected(tester, 'profile'), isTrue);
    });
  });

  group('keyboard', () {
    testWidgets(
      'bar layout: bell, avatar, then the four destinations, in order',
      (tester) async {
        await _pumpAll(tester, language: AppLanguage.fr, location: '/my-list');
        final order = <String?>[];
        while (order.lastOrNull != 'nav-myList') {
          expect(order.length, lessThan(40));
          await _tab(tester);
          order.add(focusedLabel());
        }
        // Between the avatar and the bar, the controls of the page.
        order.removeWhere((stop) => !(stop?.startsWith('nav-') ?? false));
        expect(order, [
          'nav-notifications',
          'nav-profile',
          'nav-home',
          'nav-rooms',
          'nav-discover',
          'nav-myList',
        ]);
      },
    );

    testWidgets(
      'rail layout: the four destinations, then the bell and avatar',
      (tester) async {
        await _pumpAll(
          tester,
          language: AppLanguage.fr,
          size: const Size(1280, 800),
        );
        final order = <String?>[];
        for (var i = 0; i < 6; i++) {
          await _tab(tester);
          order.add(focusedLabel());
        }
        expect(order, [
          'nav-home',
          'nav-rooms',
          'nav-discover',
          'nav-myList',
          'nav-notifications',
          'nav-profile',
        ]);
      },
    );

    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      testWidgets('${key.keyLabel} opens the focused destination, ring shown', (
        tester,
      ) async {
        await _pumpAll(tester, language: AppLanguage.fr, location: '/my-list');
        await _tabTo(tester, 'nav-rooms');
        expect(_ringOn(tester, 'rooms'), isTrue);
        expect(_ringOn(tester, 'home'), isFalse);
        expect(
          semanticsOf(tester, 'rooms').flagsCollection.isFocused.toBoolOrNull(),
          isTrue,
        );

        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(location(tester), '/rooms');
        expect(focusedLabel(), 'nav-rooms', reason: 'focus stays on the item');
        expect(_ringOn(tester, 'rooms'), isTrue);
      });
    }

    testWidgets('the avatar opens the profile from the keyboard', (
      tester,
    ) async {
      await _pumpAll(tester, language: AppLanguage.fr);
      await _tabTo(tester, 'nav-profile');
      expect(_ringOn(tester, 'profile'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(location(tester), '/me');
    });

    testWidgets('a tap shows no focus ring', (tester) async {
      await _pumpAll(tester, language: AppLanguage.fr);
      await tester.tap(nav('rooms'));
      await tester.pumpAndSettle();
      expect(_ringOn(tester, 'rooms'), isFalse);
    });

    testWidgets(
      'focus stays on the same destination when the layout switches',
      (tester) async {
        await _pumpAll(tester, language: AppLanguage.fr, location: '/my-list');
        await _tabTo(tester, 'nav-discover');

        setWindow(tester, const Size(1280, 844));
        await tester.pumpAndSettle();
        expect(rail, findsOneWidget);
        expect(focusedLabel(), 'nav-discover');
        expect(_ringOn(tester, 'discover'), isTrue);

        setWindow(tester, const Size(390, 844));
        await tester.pumpAndSettle();
        expect(bar, findsOneWidget);
        expect(focusedLabel(), 'nav-discover');
        expect(_ringOn(tester, 'discover'), isTrue);
      },
    );
  });

  testWidgets('the ring of a bar item is inside it, of a rail item outside', (
    tester,
  ) async {
    await _pumpAll(tester, language: AppLanguage.fr);
    expect(_ringInside(tester, 'home'), isTrue);
    expect(_ringInside(tester, 'myList'), isTrue);

    await _pumpAll(
      tester,
      language: AppLanguage.fr,
      size: const Size(1280, 800),
    );
    expect(_ringInside(tester, 'home'), isFalse);
  });

  group('narrow phone and large text', () {
    for (final language in AppLanguage.values) {
      for (final scale in [1.0, 1.3, 2.0, 3.1]) {
        testWidgets(
          '320 wide, text x$scale, ${language.name}: no overflow, labels whole',
          (tester) async {
            await _pumpAll(
              tester,
              language: language,
              size: const Size(320, 640),
              textScale: scale,
            );
            for (final id in [..._ids, 'profile']) {
              await tester.tap(nav(id));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull, reason: id);
            }
            final labels = l10nOf(language);
            for (final destination in AppDestination.values) {
              final rect = tester.getRect(nav(destination.name));
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(320));
              expect(
                rect.height,
                greaterThanOrEqualTo(TiedSizes.button),
                reason: 'touch target of ${destination.name}',
              );
              final text = tester.renderObject<RenderParagraph>(
                find.descendant(
                  of: nav(destination.name),
                  matching: find.text(
                    labels.destination(destination).toUpperCase(),
                  ),
                ),
              );
              expect(text.didExceedMaxLines, isFalse);
              expect(
                text.getBoxesForSelection(
                  TextSelection(
                    baseOffset: 0,
                    extentOffset: text.text.toPlainText().length,
                  ),
                ),
                hasLength(1),
                reason: '${destination.name} is on one line, not cut',
              );
            }
            final avatar = tester.getSize(nav('profile'));
            expect(avatar.width, greaterThanOrEqualTo(TiedSizes.button));
            expect(avatar.height, greaterThanOrEqualTo(TiedSizes.button));
          },
        );
      }
    }

    testWidgets('at 320 the four labels fit one row up to 130 %', (
      tester,
    ) async {
      for (final language in AppLanguage.values) {
        await _pumpAll(
          tester,
          language: language,
          size: const Size(320, 640),
          textScale: 1.3,
        );
        final tops = {for (final id in _ids) tester.getRect(nav(id)).top};
        expect(tops, hasLength(1), reason: language.name);
      }
    });

    testWidgets(
      'a short and wide window: the rail scrolls, nothing overflows',
      (tester) async {
        await _pumpAll(
          tester,
          language: AppLanguage.fr,
          size: const Size(1000, 260),
        );
        expect(rail, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('during the trial, Rooms and Discover only (#175)', () {
    for (final (size, first, last) in [
      (const Size(390, 844), 'nav-notifications', 'nav-discover'),
      (const Size(1280, 800), 'nav-rooms', 'nav-profile'),
    ]) {
      testWidgets('at ${size.width}: two destinations, the right one is '
          'selected, and the keyboard meets no other', (tester) async {
        await pumpApp(tester, language: AppLanguage.fr, size: size);
        expect(nav('home'), findsNothing);
        expect(nav('myList'), findsNothing);
        expect(isSelected(tester, 'rooms'), isTrue);
        expect(isSelected(tester, 'discover'), isFalse);

        await tester.tap(nav('discover'));
        await tester.pumpAndSettle();
        expect(location(tester), '/discover');
        expect(isSelected(tester, 'rooms'), isFalse);
        expect(isSelected(tester, 'discover'), isTrue);

        await tester.tap(nav('rooms'));
        await tester.pumpAndSettle();
        expect(location(tester), '/rooms');
        expect(isSelected(tester, 'rooms'), isTrue);

        final stops = <String?>[];
        do {
          await _tab(tester);
          stops.add(focusedLabel());
        } while (stops.length < 20 &&
            (stops.length < 2 || stops.last != stops.first));
        final around = stops.sublist(0, stops.length - 1);
        expect(around.where((stop) => stop?.startsWith('nav-') ?? false), [
          for (final id in [
            if (first == 'nav-notifications') ...[first, 'nav-profile'],
            'nav-rooms',
            'nav-discover',
            if (last == 'nav-profile') ...['nav-notifications', last],
          ])
            id,
        ]);
      });
    }

    for (final language in AppLanguage.values) {
      for (final scale in [1.0, 2.0, 3.1]) {
        testWidgets('320 wide, text x$scale, ${language.name}: whole labels, '
            'no overflow', (tester) async {
          await pumpApp(
            tester,
            language: language,
            size: const Size(320, 640),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          for (final destination in shownDestinations) {
            final rect = tester.getRect(nav(destination.name));
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(320));
            expect(rect.height, greaterThanOrEqualTo(TiedSizes.button));
            final label = l10nOf(language).destination(destination);
            final text = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: nav(destination.name),
                matching: find.text(label.toUpperCase()),
              ),
            );
            expect(
              text.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: label.length),
              ),
              hasLength(1),
              reason: '${destination.name} is on one line, not cut',
            );
          }
        });
      }
    }
  });
}
