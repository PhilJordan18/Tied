/// `--dart-define=TIED_PLAYLIST=true` shows the playlist (#38). Off until the
/// server has it and a title can be started (#40), which removes this value.
bool playlistFromEnvironment() => const bool.fromEnvironment('TIED_PLAYLIST');
