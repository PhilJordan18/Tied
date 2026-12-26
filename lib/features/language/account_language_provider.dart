import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repository_providers.dart';
import 'app_language.dart';
import 'interface_language_provider.dart';

/// Keeps the language of the interface with the account, so that the sign-in
/// e-mails follow it (#129): when the app opens, when someone signs in and when
/// the language is changed. The root widget watches it.
final accountLanguageProvider = Provider<void>((ref) {
  final session = ref.watch(sessionGateProvider);
  final language =
      ref.watch(interfaceLanguageProvider) ??
      AppLanguage.fromLocales(
        WidgetsBinding.instance.platformDispatcher.locales,
      );
  void keep() {
    if (session.currentMemberId == null) return;
    unawaited(ref.read(authClientProvider).keepLanguage(language.code));
  }

  session.addListener(keep);
  ref.onDispose(() => session.removeListener(keep));
  keep();
});
