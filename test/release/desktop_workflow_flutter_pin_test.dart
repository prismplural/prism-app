// CI guard: the desktop release workflow must build against the same Flutter
// pin as the PR workflow, so release artifacts never come from a toolchain the
// normal CI has not exercised.
//
// Run: flutter test test/release/desktop_workflow_flutter_pin_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Version literals only: `${{ env.FLUTTER_VERSION }}` does not start with a
// digit, so env-routed pins are deliberately ignored here.
final _flutterVersionLiteral = RegExp(
  r'''^\s*flutter-version:\s*['"]?(\d[^'"\s#]*)['"]?\s*$''',
  multiLine: true,
);
final _workspacePin = RegExp(
  r'''^\s*FLUTTER_VERSION:\s*['"]?(\d[^'"\s#]*)['"]?\s*$''',
  multiLine: true,
);

Set<String> _versions(RegExp pattern, String yaml) =>
    pattern.allMatches(yaml).map((match) => match.group(1)!).toSet();

void main() {
  test('all builds use the Flutter SDK tested by normal CI', () {
    final ci = File('.github/workflows/test.yml').readAsStringSync();
    final pins = _versions(_flutterVersionLiteral, ci);
    expect(
      pins,
      hasLength(1),
      reason: 'CI must pin exactly one Flutter version.',
    );

    for (final file in [
      'desktop.yaml',
      'release-candidate.yml',
      'release-toolchain-check.yml',
    ]) {
      final yaml = File('.github/workflows/$file').readAsStringSync();
      expect(_versions(_workspacePin, yaml), pins, reason: file);
      expect(_versions(_flutterVersionLiteral, yaml), isEmpty, reason: file);
      expect(yaml, contains(r'${{ env.FLUTTER_VERSION }}'), reason: file);
    }
  });
}
