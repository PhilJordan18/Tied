import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'rooms_list_provider.dart';

/// The room being created, outside its page: asking for a display name leaves
/// the page, and the name of the room must still be there on the way back
/// (#16). In memory only, and gone with the person (`SessionBoundary`).
class RoomDraft {
  RoomDraft(this._ref);

  final Ref _ref;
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

  /// A room may exist that the list does not have. Also for an answer that
  /// comes once the page is gone.
  void refreshList() {
    if (_ref.mounted) _ref.invalidate(roomsListProvider);
  }

  static String _newKey() {
    final random = Random.secure();
    return base64Url.encode([for (var i = 0; i < 18; i++) random.nextInt(256)]);
  }
}

final roomDraftProvider = Provider<RoomDraft>(RoomDraft.new);
