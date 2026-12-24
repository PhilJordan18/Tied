import 'package:material_ui/material_ui.dart';

import '../../features/auth/sign_in_screen.dart';
import '../../features/name/name_screen.dart';
import '../../features/privacy/privacy_screen.dart';
import '../../features/rooms/invitation_screen.dart';
import '../../features/rooms/join_request_screen.dart';
import '../../features/rooms/new_room_screen.dart';
import '../../l10n/app_localizations.dart';
import '../app_links.dart';
import '../shell_strings.dart';
import 'placeholder_screen.dart';

/// Provisional pages for the addresses a link can carry (#9). Each says what
/// it received; the real screens come with their features.

class TitlePage extends StatelessWidget {
  const TitlePage({super.key, required this.titleId, required this.onDiscover});

  final String titleId;
  final VoidCallback onDiscover;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return PlaceholderScreen(
      back: BackLink(
        label: labels.shellBackLink(labels.shellDiscover),
        semanticsLabel: labels.shellBackToDiscover,
        onTap: onDiscover,
      ),
      title: labels.linkTitleHeading,
      body: labels.linkTitleBody(titleId),
    );
  }
}

/// What an invitation link opens (#17), signed in or not.
class InvitationPage extends StatelessWidget {
  const InvitationPage({
    super.key,
    required this.token,
    required this.homeLabel,
    required this.onHome,
    required this.onSignIn,
    required this.onNameNeeded,
    required this.onRooms,
    required this.onRoom,
  });

  final String? token;
  final String homeLabel;
  final VoidCallback onHome;
  final VoidCallback onSignIn;
  final VoidCallback onNameNeeded;
  final VoidCallback onRooms;
  final ValueChanged<String> onRoom;

  @override
  Widget build(BuildContext context) => _StandalonePage(
    name: AppLocalizations.of(context).linkInviteHeading,
    safeArea: false,
    child: InvitationScreen(
      token: token,
      homeLabel: homeLabel,
      onHome: onHome,
      onSignIn: onSignIn,
      onNameNeeded: onNameNeeded,
      onRooms: onRooms,
      onRoom: onRoom,
    ),
  );
}

/// The page of a request that waits (#17), on the whole window.
class JoinRequestPage extends StatelessWidget {
  const JoinRequestPage({
    super.key,
    required this.requestId,
    required this.onRooms,
  });

  final String requestId;
  final VoidCallback onRooms;

  @override
  Widget build(BuildContext context) => _StandalonePage(
    name: AppLocalizations.of(context).waitTitle,
    safeArea: false,
    child: JoinRequestScreen(requestId: requestId, onRooms: onRooms),
  );
}

/// The sign-in page (#14), outside the shell. It does not navigate: signing
/// in changes the session gate and the redirect leaves the page.
class SignInPage extends StatelessWidget {
  const SignInPage({super.key, required this.onPrivacy});

  final VoidCallback onPrivacy;

  @override
  Widget build(BuildContext context) => _StandalonePage(
    name: AppLocalizations.of(context).signInTitle,
    // The page colours the status bar and keeps its content clear of it.
    safeArea: false,
    child: SignInScreen(onPrivacy: onPrivacy),
  );
}

/// The page that asks a new person for their display name (#15). It does not
/// navigate: saving changes the name gate and the redirect leaves the page.
class NamePage extends StatelessWidget {
  const NamePage({super.key});

  @override
  Widget build(BuildContext context) => _StandalonePage(
    name: AppLocalizations.of(context).nameTitle,
    safeArea: false,
    child: const NameScreen(),
  );
}

/// What Tied keeps (#175), on the whole window, signed in or not.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key, required this.wayOut, required this.onBack});

  /// See [privacyWayOut].
  final String wayOut;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final (page, spoken) = switch (parseAppLink(Uri.parse(wayOut))?.kind) {
      AppLinkKind.signIn => (labels.signInTitle, labels.privacyBackToSignIn),
      AppLinkKind.name => (labels.nameTitle, labels.privacyBackToName),
      _ => (labels.shellProfile, labels.shellBackToProfile),
    };
    return _StandalonePage(
      name: labels.privacyTitle,
      child: PrivacyScreen(
        back: BackLink(
          label: labels.shellBackLink(page),
          semanticsLabel: spoken,
          onTap: onBack,
        ),
      ),
    );
  }
}

/// The page that creates a room (#16), on the whole window.
class NewRoomPage extends StatelessWidget {
  const NewRoomPage({
    super.key,
    required this.onRooms,
    required this.onRoom,
    required this.onNameNeeded,
  });

  final VoidCallback onRooms;
  final ValueChanged<String> onRoom;
  final VoidCallback onNameNeeded;

  @override
  Widget build(BuildContext context) => _StandalonePage(
    name: AppLocalizations.of(context).roomNewTitle,
    safeArea: false,
    child: NewRoomScreen(
      onRooms: onRooms,
      onRoom: onRoom,
      onNameNeeded: onNameNeeded,
    ),
  );
}

/// A page outside the shell, with its name in the browser tab.
class _StandalonePage extends StatelessWidget {
  const _StandalonePage({
    required this.name,
    required this.child,
    this.safeArea = true,
  });

  final String name;
  final bool safeArea;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Title(
      title: AppLocalizations.of(context).pageTitle(name),
      color: Theme.of(context).colorScheme.surface,
      child: Scaffold(body: safeArea ? SafeArea(child: child) : child),
    );
  }
}
