import 'package:material_ui/material_ui.dart';

/// The file names the server accepts for a poster (#204): no escaping needed.
final _file = RegExp(r'^/[A-Za-z0-9._-]{1,100}$');

/// The widths TMDB serves, smallest first (its `/configuration`).
const _widths = [92, 154, 185, 342, 500, 780];

/// The smallest TMDB width that fills [width] logical pixels on a screen of
/// [pixelRatio], capped at `w780`.
String posterSize(double width, double pixelRatio) {
  final needed = width * pixelRatio;
  return 'w${_widths.firstWhere((w) => w >= needed, orElse: () => _widths.last)}';
}

/// The file of a poster address given by the search, or null unless it is
/// exactly `https://image.tmdb.org/t/p/<size>/<file>`.
String? posterFileOf(Uri? url) => switch (url) {
  Uri(
    scheme: 'https',
    host: 'image.tmdb.org',
    hasPort: false,
    hasQuery: false,
    hasFragment: false,
    pathSegments: ['t', 'p', final size, final file],
  )
      when RegExp(r'^(w\d{2,3}|original)$').hasMatch(size) &&
          _file.hasMatch('/$file') =>
    '/$file',
  _ => null,
};

/// Where a stored poster [file] is read at the size its place needs.
Uri? posterUri(String? file, double width, double pixelRatio) =>
    file != null && _file.hasMatch(file)
    ? Uri.parse(
        'https://image.tmdb.org/t/p/${posterSize(width, pixelRatio)}$file',
      )
    : null;

/// A poster in a place of fixed size: [placeholder] while it loads, when
/// there is none, when it fails and offline, so nothing moves. Out of the
/// semantics tree: the title is always written next to it.
class Poster extends StatelessWidget {
  const Poster({
    super.key,
    required this.file,
    required this.width,
    required this.height,
    required this.radius,
    required this.placeholder,
  });

  /// `poster_path`, such as `/abc.jpg`; null for none.
  final String? file;
  final double width;
  final double height;
  final double radius;
  final Widget placeholder;

  @override
  Widget build(BuildContext context) {
    final uri = posterUri(file, width, MediaQuery.devicePixelRatioOf(context));
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: height,
        child: uri == null
            ? placeholder
            : PosterImage(
                image: NetworkImage(uri.toString()),
                radius: radius,
                placeholder: placeholder,
              ),
      ),
    );
  }
}

/// [image] over [placeholder], faded in once over 150 ms unless it was
/// already in memory or the person reduced animations. A failure leaves the
/// placeholder and says nothing; [NetworkImage] forgets it, so the image is
/// asked for again the next time the page opens.
class PosterImage extends StatelessWidget {
  const PosterImage({
    super.key,
    required this.image,
    required this.radius,
    required this.placeholder,
  });

  final ImageProvider image;
  final double radius;
  final Widget placeholder;

  @override
  Widget build(BuildContext context) {
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        placeholder,
        ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Image(
            image: image,
            // Fills the 2:3 place; a poster of another shape is cropped,
            // never stretched.
            fit: BoxFit.cover,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            frameBuilder: (context, child, frame, synchronous) =>
                synchronous || still
                ? child
                : AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: const Duration(milliseconds: 150),
                    child: child,
                  ),
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }
}
