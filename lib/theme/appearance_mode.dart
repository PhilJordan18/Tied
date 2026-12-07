/// The seven appearance modes of Tied. All are dark.
///
/// [id] is the stable identifier written to storage. It never changes, even
/// if a mode is renamed or the order of the list changes.
enum AppearanceMode {
  noirEtBlanc('noirEtBlanc'),
  minuit('minuit'),
  amethyste('amethyste'),
  foret('foret'),
  encre('encre'),
  cacao('cacao'),
  or('or');

  const AppearanceMode(this.id);

  final String id;

  /// Mode of a first launch, and of any launch whose stored value is missing
  /// or unreadable.
  static const AppearanceMode fallback = AppearanceMode.noirEtBlanc;

  /// The mode stored under [id], or null when [id] names no mode.
  static AppearanceMode? fromId(String? id) {
    for (final mode in values) {
      if (mode.id == id) return mode;
    }
    return null;
  }
}
