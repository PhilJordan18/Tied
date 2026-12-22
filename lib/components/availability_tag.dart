import 'package:material_ui/material_ui.dart';

import '../data/catalog_repository.dart';
import '../l10n/app_localizations.dart';
import '../theme/tied_theme.dart';
import '../theme/tied_tokens.dart';
import 'dashed_border.dart';

/// Whether a title has an offer in a country. The three answers never look
/// or read alike: a filled tag for a known offer, a dashed chip for "we do
/// not know", a solid outline for "we know there is none". The difference
/// is carried by shape and wording, so it holds in every mode.
class AvailabilityTag extends StatelessWidget {
  const AvailabilityTag({super.key, required this.availability});

  final OfferAvailability availability;

  /// The words drawn for [availability].
  static String labelOf(
    AppLocalizations labels,
    OfferAvailability availability,
  ) => switch (availability) {
    OfferAvailability.available => labels.availabilityKnown,
    OfferAvailability.unknown => labels.availabilityUnknown,
    OfferAvailability.confirmedUnavailable => labels.availabilityNone,
  };

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final tied = TiedTheme.of(context);
    final palette = tied.palette;
    final known = availability == OfferAvailability.available;
    final text = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: TiedSpacing.sm,
        vertical: TiedSpacing.xs,
      ),
      child: Text(
        labelOf(labels, availability),
        // "Unknown" alone has no subject when heard after a title.
        semanticsLabel: availability == OfferAvailability.unknown
            ? labels.availabilityUnknownSpoken
            : null,
        style: tied.tag.copyWith(
          color: known ? palette.onAccent : palette.onSurfaceMuted,
        ),
      ),
    );
    const radius = TiedSpacing.sm;
    return switch (availability) {
      OfferAvailability.unknown => DashedBorder(
        color: palette.onSurfaceMuted,
        radius: radius,
        child: text,
      ),
      _ => DecoratedBox(
        decoration: BoxDecoration(
          color: known ? palette.accent : null,
          border: known ? null : Border.all(color: palette.onSurfaceMuted),
          borderRadius: BorderRadius.circular(radius),
        ),
        child: text,
      ),
    };
  }
}
