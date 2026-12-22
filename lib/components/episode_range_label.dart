import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../l10n/episode_format.dart';

/// Episode numbers as their runs: "6 à 9" in French, "6–9" in English. A
/// screen reader hears "6 to 9": the en dash has no reliable spoken form.
class EpisodeRangeLabel extends StatelessWidget {
  const EpisodeRangeLabel({
    super.key,
    required this.episodes,
    this.wrap,
    this.style,
  });

  final Iterable<int> episodes;

  /// Puts the numbers in a sentence, for example `labels.forYouCatchUp`.
  final String Function(String numbers)? wrap;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    String say(String numbers) => wrap?.call(numbers) ?? numbers;
    return Text(
      say(labels.episodeNumbers(episodes)),
      semanticsLabel: say(labels.episodeNumbersSpoken(episodes)),
      style: style,
    );
  }
}
