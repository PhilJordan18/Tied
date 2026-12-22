import 'package:flutter/foundation.dart';

/// Where people open Tied in a browser: the start of an invitation link
/// (#16). On the web, the address the app is served from. Elsewhere, this
/// build value, for example `https://tied.example`.
const publicAddressVariable = 'TIED_PUBLIC_ADDRESS';

/// Null when the build does not say: a link is then refused, never guessed.
Uri? publicAddressFromEnvironment() => kIsWeb
    ? parsePublicAddress(Uri.base.origin)
    : parsePublicAddress(const String.fromEnvironment(publicAddressVariable));

/// An origin and nothing more. Plain HTTP only on this machine.
Uri? parsePublicAddress(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    return null;
  }
  final local = const {'localhost', '127.0.0.1', '10.0.2.2'}.contains(uri.host);
  return uri.scheme == 'https' || (uri.scheme == 'http' && local) ? uri : null;
}
