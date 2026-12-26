import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:prism_plurality/core/reset/full_reset_service.dart';
import 'package:prism_plurality/core/services/desktop_preferences_repair.dart';
import 'package:prism_plurality/core/services/secure_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('repairDamagedDesktopPreferences', () {
    late Directory dir;
    late File prefs;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('prism_prefs_');
      prefs = File('${dir.path}/shared_preferences.json');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    List<File> damaged() => dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.contains('.damaged-'))
        .toList();

    test('sets aside a NUL-filled file and keeps the install marker', () async {
      final bytes = List<int>.filled(64, 0);
      prefs.writeAsBytesSync(bytes);

      expect(await repairDamagedDesktopPreferences(directory: dir), isTrue);

      expect(jsonDecode(prefs.readAsStringSync()), {
        'flutter.$kFreshInstallSentinelKey': true,
      });
      expect(damaged().single.readAsBytesSync(), bytes);
      expect(await repairDamagedDesktopPreferences(directory: dir), isFalse);
    });

    test('repairs truncated JSON and invalid UTF-8', () async {
      for (final bytes in [
        utf8.encode('{"flutter.has_launched_before":tr'),
        [0xff, 0xfe, 0x00],
      ]) {
        prefs.writeAsBytesSync(bytes);
        expect(await repairDamagedDesktopPreferences(directory: dir), isTrue);
      }
    });

    test('leaves healthy, empty and missing files alone', () async {
      expect(await repairDamagedDesktopPreferences(directory: dir), isFalse);
      expect(prefs.existsSync(), isFalse);
      for (final text in ['', '{"flutter.a":1}']) {
        prefs.writeAsStringSync(text);
        expect(await repairDamagedDesktopPreferences(directory: dir), isFalse);
        expect(prefs.readAsStringSync(), text);
      }
      expect(damaged(), isEmpty);
    });
  });

  group('isLinuxKeyringUnavailable', () {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    void respond(Future<Object?> Function(MethodCall) handler) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, handler);
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    test('detects a missing or locked keyring, on Linux only', () async {
      respond((_) async => throw PlatformException(code: 'KeyringLocked'));
      expect(await isLinuxKeyringUnavailable(isLinux: true), isTrue);
      expect(await isLinuxKeyringUnavailable(isLinux: false), isFalse);
    });

    test('is false for a working keyring and for other errors', () async {
      respond((_) async => null);
      expect(await isLinuxKeyringUnavailable(isLinux: true), isFalse);
      respond((_) async => throw PlatformException(code: 'Libsecret error'));
      expect(await isLinuxKeyringUnavailable(isLinux: true), isFalse);
    });
  });
}
