import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';

/// Minimal stand-ins for the Flutter, Riverpod and Prism APIs the rules look
/// at. The rules match these by name, so the tests do not need the real
/// packages.
const prelude = r'''
import 'dart:async';

typedef VoidCallback = void Function();
typedef WidgetBuilder = Widget Function(BuildContext context);

abstract class BuildContext {
  bool get mounted;
}

extension GoRouterHelper on BuildContext {
  void pop<T extends Object?>([T? result]) {}
}

class Widget {
  const Widget();
}

abstract class StatefulWidget extends Widget {
  const StatefulWidget();
}

abstract class State<T extends StatefulWidget> {
  late BuildContext context;
  bool get mounted => true;
  void setState(VoidCallback fn) {}
  Widget build(BuildContext context);
}

class Builder extends Widget {
  const Builder({required this.builder});
  final WidgetBuilder builder;
}

class StatefulBuilder extends Widget {
  const StatefulBuilder({required this.builder});
  final Widget Function(BuildContext context, void Function(VoidCallback) setState)
      builder;
}

class Button extends Widget {
  const Button({this.onPressed, this.onTap, this.label});
  final FutureOr<void> Function()? onPressed;
  final FutureOr<void> Function()? onTap;
  final String? label;
}

class NavigatorState {
  void pop<T extends Object?>([T? result]) {}
}

class Navigator {
  static NavigatorState of(BuildContext context, {bool rootNavigator = false}) =>
      NavigatorState();
  static void pop<T extends Object?>(BuildContext context, [T? result]) {}
}

Future<T?> showDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useRootNavigator = true,
}) async => null;

Future<T?> showGeneralDialog<T>({
  required BuildContext context,
  required Widget Function(BuildContext, Object?, Object?) pageBuilder,
}) async => null;

Future<T?> showDetailSideSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool useRootNavigator = true,
}) async => null;

class PrismDialog {
  static Future<T?> show<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    List<Widget>? actions,
  }) async => null;
}

class PrismSheet {
  static Future<T?> show<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    List<Widget>? actions,
    bool useRootNavigator = true,
  }) async => null;
}

class Ref {
  bool get mounted => true;
}

abstract class AnyNotifier<S> {
  Ref get ref => Ref();
  late S state;
}

abstract class Notifier<S> extends AnyNotifier<S> {}

abstract class AsyncNotifier<S> extends AnyNotifier<S> {}

Future<int> fetch() async => 1;

mixin SyncRecordMixin {
  Future<void> syncRecordCreate(String t, String id, Map<String, dynamic> f) async {}
  Future<void> syncRecordUpdate(String t, String id, Map<String, dynamic> f) async {}
  Future<void> syncRecordDelete(String t, String id) async {}
  Future<T> runSyncedWrite<T>(Future<T> Function() body) => body();
}

class Database {
  Future<T> transaction<T>(Future<T> Function() action) => action();
}

Future<void> triggerOutboxDrain(Database db, Object? handle) async {}

Map<String, dynamic> diffSyncFields(
  Map<String, dynamic> before,
  Map<String, dynamic> after,
) => after;

class MutationRunner {
  MutationRunner();
  factory MutationRunner.forDatabase(
    Database database, {
    void Function()? onCommitted,
  }) => MutationRunner();
}
''';

/// Rule tests written with the flagged range marked in the source:
/// `⟦Navigator.of(context)⟧.pop()`.
abstract class MarkedRuleTest extends AnalysisRuleTest {
  @override
  bool get dumpAstOnFailures => false;

  /// Extra source placed before [prelude] (imports).
  String get header => '';

  /// Asserts that the rule reports exactly the `⟦marked⟧` ranges in [body].
  Future<void> assertMarked(String body) async {
    final source = StringBuffer('$header$prelude');
    final ranges = <(int, int)>[];
    var start = -1;
    for (final rune in body.runes) {
      final char = String.fromCharCode(rune);
      if (char == '⟦') {
        start = source.length;
      } else if (char == '⟧') {
        ranges.add((start, source.length - start));
      } else {
        source.write(char);
      }
    }
    await assertDiagnostics(source.toString(), [
      for (final (offset, length) in ranges) lint(offset, length),
    ]);
  }
}
