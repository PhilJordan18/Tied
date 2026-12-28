import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../solo/solo_support.dart';
import 'home_support.dart';

Finder _key(String name) => find.byKey(ValueKey(name));
final _catchUp = _key('home-catch-up');

/// Rattraper beside the main button of the first card (#24).
void main() {
  setUpAll(loadTiedFonts);

  late FakeHome server;
  late FakeGaps gaps;
  setUp(() {
    server = FakeHome()..names = {'haikyu': named('Haikyu')};
    gaps = FakeGaps([
      gap('room-Corbeaux', [6, 7], work: 'haikyu'),
      gap('room-Autres', [3], work: 'haikyu'),
    ]);
  });

  Future<void> open(WidgetTester tester, {double textScale = 1}) => pumpApp(
    tester,
    language: AppLanguage.fr,
    textScale: textScale,
    destinations: null,
    overrides: [
      playlistShownProvider.overrideWithValue(true),
      resumesRepositoryProvider.overrideWithValue(HomeResumes(server)),
      historyRepositoryProvider.overrideWithValue(HomeHistory(server)),
      roomsRepositoryProvider.overrideWithValue(HomeRooms(server)),
      joinRequestsRepositoryProvider.overrideWithValue(HomeRequests(server)),
      playlistRepositoryProvider.overrideWithValue(HomePlaylist(server)),
      sessionsRepositoryProvider.overrideWithValue(gaps),
    ],
  );

  testWidgets('the viewing of the room of the card goes with the tap', (
    tester,
  ) async {
    server.cards = [
      inRoom('Corbeaux', work: 'haikyu', resume: 8, missed: [6, 7]),
    ];
    await open(tester);
    expect(_catchUp, findsOneWidget);
    await tester.tap(_catchUp);
    await tester.pumpAndSettle();
    expect(
      location(tester),
      '/rooms/room-Corbeaux/catch-up/cycle-room-Corbeaux?from=%2F',
    );
  });

  testWidgets('no gap on the server, or no list: no button, Home stands', (
    tester,
  ) async {
    server.cards = [
      inRoom('Corbeaux', work: 'haikyu', resume: 8, missed: [6, 7]),
    ];
    gaps.laterFailure = const DataFailure(FailureKind.offline);
    gaps.reads = 1;
    await open(tester);
    expect(_catchUp, findsNothing);
    expect(_key('home-main'), findsOneWidget);
  });

  testWidgets('large text: one under the other, and it fits', (tester) async {
    server.cards = [
      inRoom('Corbeaux', work: 'haikyu', resume: 8, missed: [6, 7]),
    ];
    await open(tester, textScale: 2);
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(_catchUp).dy,
      greaterThan(tester.getBottomLeft(_key('home-main')).dy),
    );
  });
}
