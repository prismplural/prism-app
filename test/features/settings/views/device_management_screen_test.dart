import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_plurality/core/sync/prism_sync_providers.dart';
import 'package:prism_plurality/features/settings/providers/device_management_provider.dart';
import 'package:prism_plurality/features/settings/views/device_management_screen.dart';
import 'package:prism_plurality/l10n/app_localizations.dart';

class _FakeDeviceList extends DeviceListNotifier {
  _FakeDeviceList(this.ids);

  final List<String> ids;

  @override
  Future<List<Device>> build() async => [
    for (final id in ids) Device(deviceId: id, epoch: 1, status: 'active'),
  ];
}

void main() {
  testWidgets('opening the screen again shows a device paired since', (
    tester,
  ) async {
    final ids = ['aaaaaa', 'bbbbbb'];
    final container = ProviderContainer(
      overrides: [
        deviceListProvider.overrideWith(() => _FakeDeviceList(ids)),
        nodeIdProvider.overrideWith((ref) async => 'aaaaaa'),
      ],
    );
    addTearDown(container.dispose);

    Future<void> show(Widget home) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: home,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(const DeviceManagementScreen());
    expect(find.text('bbbbbb'), findsOneWidget);
    expect(find.text('cccccc'), findsNothing);

    await show(const SizedBox.shrink());
    ids.add('cccccc');
    await show(const DeviceManagementScreen());
    expect(find.text('cccccc'), findsOneWidget);
  });
}
