import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_plurality/shared/extensions/app_localizations_extension.dart';

/// Loads only the date data the app itself has. `initializeDateFormatting`
/// adds more locales and would hide a missing one.
Future<BuildContext> _pump(
  WidgetTester tester, {
  required Locale platform,
  Locale app = const Locale('en'),
}) async {
  tester.platformDispatcher.localeTestValue = platform;
  addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  late BuildContext captured;
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(alwaysUse24HourFormat: true),
      child: Localizations(
        locale: app,
        delegates: GlobalMaterialLocalizations.delegates,
        child: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return captured;
}

void main() {
  final date = DateTime(2024, 3, 9, 14, 30);

  testWidgets('keeps a regional locale intl only knows by language', (
    tester,
  ) async {
    final context = await _pump(tester, platform: const Locale('en', 'CR'));
    expect(context.dateLocale, 'en_CR');
    expect(context.formatDateTime(date), contains('14:30'));
  });

  testWidgets('formats dates when the system has no language set', (
    tester,
  ) async {
    for (final name in ['C', 'POSIX']) {
      final context = await _pump(tester, platform: Locale(name));
      expect(context.formatDateTime(date), contains('Mar 9, 2024'));
    }
  });

  testWidgets('falls back to the language chosen in the app', (tester) async {
    final context = await _pump(
      tester,
      platform: const Locale('C'),
      app: const Locale('es'),
    );
    expect(context.dateLocale, 'es');
  });
}
