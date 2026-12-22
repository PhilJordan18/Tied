/// The profile of the signed-in person. Only the display name for now; the
/// country and the languages come with the next slices of #15.
abstract interface class ProfileRepository {
  /// The name the person chose, or null when they have not chosen one yet.
  Future<String?> displayName();

  /// Saves [name] and returns it as the server wrote it. Fails when nothing
  /// was written.
  Future<String> setDisplayName(String name);
}

/// The limit of the server, in code points.
const int displayNameLimit = 80;

const _blank =
    r' \u00AD\u034F\u061C\u115F\u1160\u1680\u180E\u2000-\u200F'
    r'\u202A-\u202F\u205F-\u206F\u2800\u3000\u3164\uFEFF\uFFA0';

final _spaces = RegExp(r'[\s\u0000-\u001F\u007F-\u00A0\u2028\u2029]+');
final _edges = RegExp('^[$_blank]+|[$_blank]+\$', unicode: true);
final _invisible = RegExp(
  '^[$_blank'
  r'\uFE00-\uFE0F\uFFFC\u{E0001}\u{E0020}-\u{E007F}\u{E0100}-\u{E01EF}]*$',
  unicode: true,
);

/// [input] as the server would write it (`clean_name`, #73), or null when
/// nothing in it can be seen. The length is not checked here.
String? cleanDisplayName(String input) {
  final name = input.replaceAll(_spaces, ' ').replaceAll(_edges, '');
  return _invisible.hasMatch(name) ? null : name;
}
