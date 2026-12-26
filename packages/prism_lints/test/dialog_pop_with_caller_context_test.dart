import 'package:prism_lints/src/rules/dialog_pop_with_caller_context.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DialogPopWithCallerContextTest);
  });
}

@reflectiveTest
class DialogPopWithCallerContextTest extends MarkedRuleTest {
  @override
  void setUp() {
    rule = DialogPopWithCallerContext();
    super.setUp();
  }

  // 88991ad1: screenshot_detector.dart before the fix.
  Future<void> test_prismDialogAction_navigatorOfCallerContext() async {
    await assertMarked(r'''
void f(BuildContext context) {
  PrismDialog.show<void>(
    context: context,
    builder: (_) => const Widget(),
    actions: [
      Button(onPressed: () => ⟦Navigator.of(context)⟧.pop(), label: 'OK'),
    ],
  );
}
''');
  }

  // 88991ad1 after the fix.
  Future<void> test_prismDialogAction_rootNavigator_ok() async {
    await assertMarked(r'''
void f(BuildContext context) {
  PrismDialog.show<void>(
    context: context,
    builder: (_) => const Widget(),
    actions: [
      Button(
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
      ),
    ],
  );
}
''');
  }

  // d6811c57 after the fix: each action pops with its own Builder context.
  Future<void> test_builderContext_ok() async {
    await assertMarked(r'''
void f(BuildContext context) {
  PrismDialog.show<bool>(
    context: context,
    builder: (_) => const Widget(),
    actions: [
      Builder(
        builder: (dialogContext) => Button(
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ),
    ],
  );
}
''');
  }

  Future<void> test_builderParameterShadowsCallerContext_ok() async {
    await assertMarked(r'''
void f(BuildContext context) {
  showDialog<void>(
    context: context,
    builder: (context) => Button(
      onPressed: () => Navigator.of(context).pop(),
    ),
  );
}
''');
  }

  // c1779a90: the OK action popped the result with the caller's context.
  Future<void> test_showDialog_popWithResult() async {
    await assertMarked(r'''
void f(BuildContext context) {
  showDialog<int>(
    context: context,
    builder: (dialogContext) => Button(
      onPressed: () {
        ⟦Navigator.of(context)⟧.pop(3);
      },
    ),
  );
}
''');
  }

  Future<void> test_goRouterPop_and_staticPop() async {
    await assertMarked(r'''
void f(BuildContext context) {
  PrismSheet.show<void>(
    context: context,
    builder: (_) => Button(onPressed: () => ⟦context.pop()⟧),
    actions: [Button(onTap: () => ⟦Navigator.pop(context)⟧)],
  );
}
''');
  }

  Future<void> test_positionalContext_sideSheet_and_generalDialog() async {
    await assertMarked(r'''
void f(BuildContext context) {
  showDetailSideSheet<void>(
    context,
    builder: (_) => Button(onPressed: () => ⟦Navigator.of(context)⟧.pop()),
  );
  showGeneralDialog<void>(
    context: context,
    pageBuilder: (_, _, _) =>
        Button(onPressed: () => ⟦Navigator.of(context)⟧.pop()),
  );
}
''');
  }

  Future<void> test_useRootNavigatorFalse_ok() async {
    await assertMarked(r'''
void f(BuildContext context) {
  showDialog<void>(
    context: context,
    useRootNavigator: false,
    builder: (_) => Button(onPressed: () => Navigator.of(context).pop()),
  );
}
''');
  }

  Future<void> test_outsideOpenerArguments_ok() async {
    await assertMarked(r'''
void f(BuildContext context) {
  Navigator.of(context).pop();
  context.pop();
}
''');
  }
}
