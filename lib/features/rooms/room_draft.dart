import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The room being created, outside its page: asking for a display name leaves
/// the page, and the name of the room must still be there on the way back
/// (#16). In memory only, and gone with the person (`SessionBoundary`).
class RoomDraft {
  String name = '';

  /// The same for every attempt of one form, so that trying again never
  /// creates a second room.
  String requestKey = _newKey();

  /// Whether the page is left for the display name, and will come back.
  bool keep = false;

  /// The form was left.
  void left() {
    if (!keep) {
      name = '';
      requestKey = _newKey();
    }
    keep = false;
  }

  static String _newKey() {
    final random = Random.secure();
    return base64Url.encode([for (var i = 0; i < 18; i++) random.nextInt(256)]);
  }
}

final roomDraftProvider = Provider<RoomDraft>((ref) => RoomDraft());
