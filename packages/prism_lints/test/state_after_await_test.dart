import 'package:prism_lints/src/rules/state_after_await.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(SetStateAfterAwaitTest);
    defineReflectiveTests(NotifierStateAfterAwaitTest);
  });
}

const _widget = r'''
class W extends StatefulWidget {
  const W();
}
''';

@reflectiveTest
class SetStateAfterAwaitTest extends MarkedRuleTest {
  @override
  void setUp() {
    rule = SetStateAfterAwait();
    super.setUp();
  }

  Future<void> assertState(String members) => assertMarked('''
$_widget
class S extends State<W> {
  int _value = 0;
  bool _busy = false;
  @override
  Widget build(BuildContext context) => const Widget();
$members
}
''');

  // 1457838f: slider_field_widgets.dart before the fix.
  Future<void> test_setStateAfterAwait() async {
    await assertState(r'''
  Future<void> commit() async {
    final v = await fetch();
    ⟦setState⟧(() => _value = v);
  }
''');
  }

  Future<void> test_earlyReturn_ok() async {
    await assertState(r'''
  Future<void> commit() async {
    final v = await fetch();
    if (!mounted) return;
    setState(() => _value = v);
  }
''');
  }

  // 2da52af4 after the fix.
  Future<void> test_ifMounted_ok() async {
    await assertState(r'''
  Future<void> commit() async {
    final v = await fetch();
    if (mounted) setState(() => _value = v);
  }
''');
  }

  Future<void> test_combinedCondition_ok() async {
    await assertState(r'''
  Future<void> commit() async {
    final v = await fetch();
    if (v == 0 || !mounted) return;
    setState(() => _value = v);
  }
''');
  }

  Future<void> test_beforeAwait_ok() async {
    await assertState(r'''
  Future<void> commit() async {
    setState(() => _busy = true);
    await fetch();
  }
''');
  }

  Future<void> test_secondAwaitAfterCheck() async {
    await assertState(r'''
  Future<void> commit() async {
    await fetch();
    if (!mounted) return;
    setState(() => _busy = true);
    await fetch();
    ⟦setState⟧(() => _busy = false);
  }
''');
  }

  Future<void> test_checkInsideBranchDoesNotCoverLaterCode() async {
    await assertState(r'''
  Future<void> commit() async {
    final v = await fetch();
    if (v > 0) {
      if (!mounted) return;
      setState(() => _value = v);
    }
    ⟦setState⟧(() => _busy = false);
  }
''');
  }

  Future<void> test_catchAndFinallyAfterAwaitInTry() async {
    await assertState(r'''
  Future<void> commit() async {
    try {
      await fetch();
      if (!mounted) return;
      setState(() => _value = 1);
    } catch (_) {
      ⟦setState⟧(() => _value = -1);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
''');
  }

  Future<void> test_loop_laterIterationIsAfterAwait() async {
    await assertState(r'''
  Future<void> commit() async {
    for (var i = 0; i < 3; i++) {
      ⟦setState⟧(() => _value = i);
      await fetch();
    }
  }
''');
  }

  Future<void> test_asyncClosure() async {
    await assertState(r'''
  Widget button() => Button(
    onPressed: () async {
      await fetch();
      ⟦setState⟧(() => _value = 1);
    },
  );
''');
  }

  Future<void> test_syncClosureAfterAwait_notTracked_ok() async {
    await assertState(r'''
  Future<void> commit() async {
    await fetch();
    void later() => setState(() => _value = 1);
    later;
  }
''');
  }

  Future<void> test_statefulBuilderSetState_ok() async {
    await assertState(r'''
  Widget dialog() => StatefulBuilder(
    builder: (context, setState) => Button(
      onPressed: () async {
        await fetch();
        setState(() {});
      },
    ),
  );
''');
  }

  Future<void> test_notAStateClass_ok() async {
    await assertMarked(r'''
class NotState {
  void setState(void Function() fn) {}
  Future<void> commit() async {
    await fetch();
    setState(() {});
  }
}
''');
  }
}

@reflectiveTest
class NotifierStateAfterAwaitTest extends MarkedRuleTest {
  @override
  void setUp() {
    rule = NotifierStateAfterAwait();
    super.setUp();
  }

  // 5f2cb8ef: chat_providers.dart before the fix.
  Future<void> test_stateEqualsAwait() async {
    await assertMarked(r'''
class N extends AsyncNotifier<int> {
  Future<void> markRead() async {
    ⟦state⟧ = await fetch();
  }
}
''');
  }

  // 5f2cb8ef after the fix.
  Future<void> test_awaitIntoLocalThenGuard_ok() async {
    await assertMarked(r'''
class N extends AsyncNotifier<int> {
  Future<void> markRead() async {
    final next = await fetch();
    if (ref.mounted) {
      state = next;
    }
  }
}
''');
  }

  Future<void> test_stateAfterAwait() async {
    await assertMarked(r'''
class N extends Notifier<int> {
  Future<void> load() async {
    state = 0;
    final next = await fetch();
    ⟦state⟧ = next;
    ⟦this.state⟧ = next + 1;
  }
}
''');
  }

  Future<void> test_earlyReturn_ok() async {
    await assertMarked(r'''
class N extends Notifier<int> {
  Future<void> load() async {
    final next = await fetch();
    if (!ref.mounted) return;
    state = next;
  }
}
''');
  }

  Future<void> test_localNamedState_ok() async {
    await assertMarked(r'''
class N extends Notifier<int> {
  Future<int> load() async {
    var state = 0;
    state = await fetch();
    return state;
  }
}
''');
  }

  Future<void> test_notANotifier_ok() async {
    await assertMarked(r'''
class Plain {
  int state = 0;
  Future<void> load() async {
    state = await fetch();
  }
}
''');
  }
}
