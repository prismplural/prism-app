import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

import 'src/rules/async_tap_without_reentry_guard.dart';
import 'src/rules/dialog_pop_with_caller_context.dart';
import 'src/rules/full_row_sync_update.dart';
import 'src/rules/state_after_await.dart';
import 'src/rules/sync_emission_in_transaction.dart';

/// Entry point read by the Dart analysis server.
final plugin = PrismLintsPlugin();

class PrismLintsPlugin extends Plugin {
  @override
  String get name => 'prism_lints';

  @override
  void register(PluginRegistry registry) {
    // Registered as warning rules so they are on without a `diagnostics:`
    // entry. The severity each one reports at is in `src/severities.dart`.
    registry.registerWarningRule(DialogPopWithCallerContext());
    registry.registerWarningRule(SetStateAfterAwait());
    registry.registerWarningRule(NotifierStateAfterAwait());
    registry.registerWarningRule(SyncEmissionInTransaction());
    registry.registerWarningRule(MutationRunnerWithoutOnCommitted());
    registry.registerWarningRule(FullRowSyncUpdate());
    registry.registerWarningRule(AsyncTapWithoutReentryGuard());
  }
}
