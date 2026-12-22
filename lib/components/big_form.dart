import 'package:material_ui/material_ui.dart';

import '../theme/tied_tokens.dart';

/// The pieces of a page that asks for one thing: the sign-in (#14) and the
/// display name (#15).

/// The title of such a page, larger than anywhere else.
class BigHeading extends StatelessWidget {
  const BigHeading(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    // One line at any text size: a word is never cut in two.
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        title.toUpperCase(),
        semanticsLabel: title,
        softWrap: false,
        style: Theme.of(context).textTheme.displayLarge,
      ),
    ),
  );
}

/// Drawn above the field, as in the mock-up. The field below is named with
/// the same text for a screen reader, so this one is not read twice.
class BigFieldLabel extends StatelessWidget {
  const BigFieldLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: TiedSpacing.sm),
    child: ExcludeSemantics(
      child: Text(label, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

/// The one main button. [working]: not dimmed, the words are the news.
ButtonStyle bigButtonStyle(ThemeData theme, {bool working = false}) =>
    FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(64),
      textStyle: theme.textTheme.titleMedium?.copyWith(fontSize: 18),
      disabledBackgroundColor: working ? theme.colorScheme.primary : null,
      disabledForegroundColor: working ? theme.colorScheme.onPrimary : null,
    );

/// What a button says while it works and once it is done, read out when it
/// changes. A mark goes with the words, never alone.
class ButtonStatus extends StatelessWidget {
  const ButtonStatus(this.label, {super.key, this.done = false});

  final String label;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    return Semantics(
      liveRegion: true,
      // Not a row: large words go under the mark rather than being cut.
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: TiedSpacing.md,
        children: [
          if (done)
            const Icon(Icons.check)
          else if (!still)
            SizedBox.square(
              dimension: 18,
              child: ExcludeSemantics(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: DefaultTextStyle.of(context).style.color,
                ),
              ),
            ),
          Text(label),
        ],
      ),
    );
  }
}
