// Google sign-in on iOS needs its configuration in Info.plist.
//
// GoogleService-Info.plist is not part of the app bundle (the Xcode project has
// no reference to it), so the Google SDK found no configuration and raised
// "No active configuration. Make sure GIDClientID is set in Info.plist" the
// moment the Google button was tapped — a hard crash, on every iOS build. And
// without a client ID the plugin also drops the server client ID Dart passes
// in, so the token the backend verifies would be missing even once the crash
// was gone.
//
// Nothing here runs Google's SDK; it holds the file the SDK reads to the
// things the SDK itself checks, and to the value the backend expects.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _plistString(String plist, String key) {
  final m = RegExp('<key>$key</key>\\s*<string>([^<]*)</string>').firstMatch(plist);
  return m?.group(1)?.trim() ?? '';
}

void main() {
  final plist = File('ios/Runner/Info.plist').readAsStringSync();

  test('Info.plist names the iOS client the SDK signs in with', () {
    final id = _plistString(plist, 'GIDClientID');
    expect(id, endsWith('.apps.googleusercontent.com'),
        reason: 'missing, the SDK throws "No active configuration"');
  });

  test("and the URL scheme the SDK checks for is registered", () {
    // The SDK raises "Your app is missing support for the following URL
    // schemes" unless the reversed client ID is one of the app's schemes.
    final id = _plistString(plist, 'GIDClientID');
    final reversed =
        'com.googleusercontent.apps.${id.replaceAll('.apps.googleusercontent.com', '')}';
    expect(plist, contains('<string>$reversed</string>'));
  });

  test('GIDServerClientID is the Web client the backend verifies against', () {
    final server = _plistString(plist, 'GIDServerClientID');
    expect(server, isNotEmpty);
    for (final flavor in ['production', 'qa']) {
      final defines = jsonDecode(File('flavors/$flavor.json').readAsStringSync())
          as Map<String, dynamic>;
      expect(server, defines['GOOGLE_SERVER_CLIENT_ID'],
          reason: '$flavor: Dart asks for this one; iOS must agree');
    }
  });
}
