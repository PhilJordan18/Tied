import 'dart:io';

import 'package:flutter/services.dart';
import 'package:tied/theme/tied_tokens.dart';

/// Loads the bundled fonts into the test engine, so text is drawn with the
/// real families instead of the test font.
Future<void> loadTiedFonts() async {
  Future<ByteData> read(String name) async =>
      ByteData.sublistView(await File('assets/fonts/$name').readAsBytes());

  final display = FontLoader(TiedFonts.display)
    ..addFont(read('BarlowCondensed-SemiBold.ttf'))
    ..addFont(read('BarlowCondensed-Bold.ttf'))
    ..addFont(read('BarlowCondensed-ExtraBold.ttf'));
  final text = FontLoader(TiedFonts.text)..addFont(read('DMSans-Variable.ttf'));
  await display.load();
  await text.load();
}
