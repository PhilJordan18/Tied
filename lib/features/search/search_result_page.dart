import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart';
import '../../l10n/app_localizations.dart';
import 'title_search_screen.dart';

/// The chosen result, until the title page exists (#34). The result lives
/// in memory only: after a reload there is none, and the page goes back.
class SearchResultPage extends ConsumerWidget {
  const SearchResultPage({super.key, required this.onDiscover});

  final VoidCallback onDiscover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final result = ref.watch(openedSearchResultProvider);
    if (result == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onDiscover());
      return const SizedBox.shrink();
    }
    return PlaceholderScreen(
      back: BackLink(
        label: labels.shellBackLink(labels.shellDiscover),
        semanticsLabel: labels.shellBackToDiscover,
        onTap: onDiscover,
      ),
      title: result.title,
      body: labels.searchOpenedSoon,
    );
  }
}
