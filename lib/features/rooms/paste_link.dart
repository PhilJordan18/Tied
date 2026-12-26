import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_links.dart' show invitationTokenIn;
import '../../components/state_views.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';

/// Opens the invitation link that the person copied, or says that there is
/// none.
class PasteLinkButton extends StatefulWidget {
  const PasteLinkButton({super.key, required this.onInvitation});

  /// Opens the invitation of the link that was pasted, by its token.
  final ValueChanged<String> onInvitation;

  @override
  State<PasteLinkButton> createState() => _PasteLinkButtonState();
}

class _PasteLinkButtonState extends State<PasteLinkButton> {
  bool _nothingToPaste = false;
  final _pasteProblem = GlobalKey();

  Future<void> _paste() async {
    // Said again if it happens again.
    setState(() => _nothingToPaste = false);
    String? token;
    try {
      final copied = await Clipboard.getData(Clipboard.kTextPlain);
      token = invitationTokenIn(copied?.text ?? '');
    } on Object {
      // Refused by the person or the browser: the same as nothing copied.
    }
    if (!mounted) return;
    setState(() => _nothingToPaste = token == null);
    if (token != null) return widget.onInvitation(token);
    // The button may be the last thing on screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final problem = _pasteProblem.currentContext;
      if (problem != null) Scrollable.ensureVisible(problem, alignment: 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('rooms-paste'),
            onPressed: _paste,
            child: Text(labels.pasteLink),
          ),
        ),
        if (_nothingToPaste) ...[
          const SizedBox(height: TiedSpacing.md),
          StateCard(key: _pasteProblem, title: labels.pasteLinkNone),
        ],
      ],
    );
  }
}
