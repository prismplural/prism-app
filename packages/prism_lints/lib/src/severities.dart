import 'package:analyzer/error/error.dart';

/// Rollout severity of each rule.
///
/// A rule with no hits in the app's `lib/` is a WARNING. A rule that still has
/// hits there stays at INFO until they are cleared, then moves to WARNING.
/// The counts are from the first run over `lib/` (2026-12-26).
abstract final class Severities {
  static const dialogPopWithCallerContext = DiagnosticSeverity.INFO; // 4
  static const setStateAfterAwait = DiagnosticSeverity.INFO; // 16
  static const notifierStateAfterAwait = DiagnosticSeverity.INFO; // 236
  static const syncEmissionInTransaction = DiagnosticSeverity.WARNING;
  static const mutationRunnerWithoutOnCommitted = DiagnosticSeverity.INFO; // 1
  static const fullRowSyncUpdate = DiagnosticSeverity.WARNING;
  static const asyncTapWithoutReentryGuard = DiagnosticSeverity.INFO; // 8
}
