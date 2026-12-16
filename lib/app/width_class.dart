/// The four width classes of the shell (design notes, component 12).
enum WidthClass {
  /// Under 600: bottom bar, content on the full width.
  compact,

  /// 600 to 839: bottom bar, content centred.
  medium,

  /// 840 to 1199: labelled rail.
  expanded,

  /// 1200 and up: rail with the account label, content capped and centred.
  large;

  bool get usesRail => this == expanded || this == large;

  static const double mediumFrom = 600;
  static const double expandedFrom = 840;
  static const double largeFrom = 1200;

  /// Width of the content column in the medium class.
  static const double mediumContent = 600;

  /// Width cap of the whole layout in the large class.
  static const double largeCap = 1440;

  /// The class of a window [width] logical pixels wide, with text drawn
  /// [textScale] times larger than the default.
  ///
  /// Large text falls back one class or more: the thresholds apply to the
  /// width divided by the text scale, so a 720 window at 200 % is laid out
  /// like a 360 one. A scale under 1 does not promote a window.
  static WidthClass of(double width, {double textScale = 1}) {
    final effective = width / (textScale < 1 ? 1 : textScale);
    if (effective < mediumFrom) return compact;
    if (effective < expandedFrom) return medium;
    if (effective < largeFrom) return expanded;
    return large;
  }
}
