import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/poster.dart';
import 'package:tied/components/title_row.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';

/// An image that never answers: the page must not wait for it.
class _Never extends ImageProvider<_Never> {
  @override
  Future<_Never> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Never key, ImageDecoderCallback decode) =>
      _Pending();
}

class _Pending extends ImageStreamCompleter {}

Widget _place(Widget child, {bool still = false, bool reduce = false}) =>
    MaterialApp(
      theme: tiedTheme(AppearanceMode.noirEtBlanc),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still, reduceMotion: reduce),
        child: Scaffold(body: Center(child: child)),
      ),
    );

/// A 1 × 1 transparent PNG.
final _pixel = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0B,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x60,
  0x00,
  0x02,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x7A,
  0x5E,
  0xAB,
  0x3F,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

const _tile = ColoredBox(color: Color(0xFF444444), child: Text('F'));

void main() {
  test('the size asked for is the smallest width that fills the place', () {
    expect(posterSize(38, 1), 'w92');
    expect(posterSize(38, 2), 'w92');
    expect(posterSize(38, 3), 'w154');
    expect(posterSize(100, 1), 'w154');
    expect(posterSize(100, 2), 'w342');
    expect(posterSize(100, 3), 'w342');
    expect(posterSize(180, 3), 'w780');
    expect(posterSize(400, 3), 'w780', reason: 'capped');
  });

  test('a search poster address is accepted only from image.tmdb.org', () {
    expect(
      posterFileOf(Uri.parse('https://image.tmdb.org/t/p/w342/abc_1-2.jpg')),
      '/abc_1-2.jpg',
    );
    for (final refused in [
      null,
      'http://image.tmdb.org/t/p/w342/abc.jpg',
      'https://image.tmdb.org.example/t/p/w342/abc.jpg',
      'https://example.com/t/p/w342/abc.jpg',
      'https://image.tmdb.org:8443/t/p/w342/abc.jpg',
      'https://image.tmdb.org/t/p/w342/abc.jpg?x=1',
      'https://image.tmdb.org/x/p/w342/abc.jpg',
      'https://image.tmdb.org/t/p/big/abc.jpg',
      'https://image.tmdb.org/t/p/w342/a%20b.jpg',
      'https://image.tmdb.org/t/p/w342/dir/abc.jpg',
    ]) {
      expect(
        posterFileOf(refused == null ? null : Uri.parse(refused)),
        isNull,
        reason: refused,
      );
    }
  });

  test('a stored file gives the address of the size its place needs', () {
    expect(
      posterUri('/abc.jpg', 100, 3).toString(),
      'https://image.tmdb.org/t/p/w342/abc.jpg',
    );
    expect(posterUri('abc.jpg', 100, 3), isNull);
    expect(posterUri(null, 100, 3), isNull);
  });

  testWidgets('a purged title shows the tile and asks for nothing', (
    tester,
  ) async {
    await tester.pumpWidget(
      _place(
        const Poster(
          file: null,
          width: 100,
          height: 150,
          radius: 12,
          placeholder: _tile,
        ),
      ),
    );
    expect(find.byType(Image), findsNothing);
    expect(find.text('F'), findsOneWidget);
    expect(tester.getSize(find.byType(Poster)), const Size(100, 150));
  });

  testWidgets('the tile stays, same size, while an image never answers', (
    tester,
  ) async {
    await tester.pumpWidget(
      _place(
        SizedBox(
          width: 38,
          height: 57,
          child: PosterImage(image: _Never(), radius: 4, placeholder: _tile),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('F'), findsOneWidget);
    expect(tester.getSize(find.byType(PosterImage)), const Size(38, 57));
  });

  testWidgets('a failed image is silent, keeps the tile, and is asked for '
      'again next time', (tester) async {
    // The test binding answers every request with an error.
    await tester.pumpWidget(
      _place(
        const Poster(
          file: '/abc.jpg',
          width: 38,
          height: 57,
          radius: 4,
          placeholder: _tile,
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('F'), findsOneWidget);
    expect(tester.getSize(find.byType(Poster)), const Size(38, 57));
    final address = posterUri('/abc.jpg', 38, tester.view.devicePixelRatio)!;
    expect(
      PaintingBinding.instance.imageCache.containsKey(
        NetworkImage(address.toString()),
      ),
      isFalse,
    );
  });

  testWidgets('a place reused for another title shows the tile, not the '
      'last poster, until the new one answers', (tester) async {
    final first = MemoryImage(_pixel);
    Widget place(ImageProvider image) => _place(
      SizedBox(
        width: 38,
        height: 57,
        child: PosterImage(image: image, radius: 4, placeholder: _tile),
      ),
      still: true,
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(place(first));
      await precacheImage(first, tester.element(find.byType(PosterImage)));
    });
    await tester.pump();
    RawImage shown() => tester.widget<RawImage>(find.byType(RawImage));
    expect(shown().image, isNotNull);
    await tester.pumpWidget(place(_Never()));
    expect(shown().image, isNull);
    expect(find.text('F'), findsOneWidget);
  });

  testWidgets('a poster of another shape is cropped, never stretched', (
    tester,
  ) async {
    await tester.pumpWidget(
      _place(
        const Poster(
          file: '/abc.jpg',
          width: 100,
          height: 150,
          radius: 12,
          placeholder: _tile,
        ),
      ),
    );
    expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.cover);
  });

  testWidgets('the image fades in once, unless animations are reduced', (
    tester,
  ) async {
    Widget image({bool still = false, bool reduce = false}) => _place(
      SizedBox(
        width: 38,
        height: 57,
        child: PosterImage(image: _Never(), radius: 4, placeholder: _tile),
      ),
      still: still,
      reduce: reduce,
    );
    await tester.pumpWidget(image());
    final fade = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
    expect(fade.opacity, 0);
    expect(fade.duration, const Duration(milliseconds: 150));
    await tester.pumpWidget(image(still: true));
    expect(find.byType(AnimatedOpacity), findsNothing);
    await tester.pumpWidget(image(reduce: true));
    expect(find.byType(AnimatedOpacity), findsNothing, reason: 'iOS');
  });

  testWidgets('a screen reader hears the title once, never the poster', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _place(
        const SizedBox(
          width: 300,
          child: TitleRow(title: 'Frieren', posterFile: '/abc.jpg'),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Frieren'), findsOneWidget);
    expect(find.bySemanticsLabel('F'), findsNothing);
    expect(tester.getSize(find.byType(Poster)), const Size(38, 57));
    semantics.dispose();
  });
}
