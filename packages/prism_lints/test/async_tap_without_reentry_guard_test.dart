import 'package:prism_lints/src/rules/async_tap_without_reentry_guard.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AsyncTapWithoutReentryGuardTest);
  });
}

@reflectiveTest
class AsyncTapWithoutReentryGuardTest extends MarkedRuleTest {
  @override
  void setUp() {
    rule = AsyncTapWithoutReentryGuard();
    super.setUp();
  }

  Future<void> assertState(String members, {String tap = '_save'}) =>
      assertMarked('''
class W extends StatefulWidget {
  const W();
}

class S extends State<W> {
  bool _saving = false;
  bool _valid = true;
  @override
  Widget build(BuildContext context) => Button(onPressed: $tap);
$members
}
''');

  // 6c70ff88: biometric_setup_step.dart before the fix.
  Future<void> test_noGuard() async {
    await assertState(r'''
  Future<void> ⟦_save⟧() async {
    setState(() => _saving = true);
    await fetch();
    if (mounted) setState(() => _saving = false);
  }
''');
  }

  // 6c70ff88 after the fix.
  Future<void> test_guard_ok() async {
    await assertState(r'''
  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    await fetch();
    if (mounted) setState(() => _saving = false);
  }
''');
  }

  // ac4a2ec2: compose_post_sheet.dart, before then after.
  Future<void> test_unrelatedGuardOnly() async {
    await assertState(r'''
  Future<void> ⟦_save⟧() async {
    if (!_valid) return;
    setState(() => _saving = true);
    await fetch();
  }
''');
  }

  Future<void> test_combinedGuard_ok() async {
    await assertState(r'''
  Future<void> _save() async {
    if (_saving || !_valid) return;
    setState(() => _saving = true);
    await fetch();
  }
''');
  }

  // 77426cfb: delete_group_sheet.dart _deleteAll raised the flag after the
  // confirm dialog's await.
  Future<void> test_setAfterFirstAwait() async {
    await assertState(r'''
  Future<void> ⟦_save⟧() async {
    if (_saving) return;
    final v = await fetch();
    if (v == 0 || !mounted) return;
    setState(() => _saving = true);
    await fetch();
  }
''');
  }

  Future<void> test_guardThroughGetter_ok() async {
    await assertState(r'''
  bool get _canSave => !_saving && _valid;
  Future<void> _save() async {
    if (!_canSave) return;
    setState(() => _saving = true);
    await fetch();
  }
''');
  }

  Future<void> test_wrappingGuard_ok() async {
    await assertState(r'''
  Future<void> _save() async {
    if (!_saving) {
      _saving = true;
      await fetch();
    }
  }
''');
  }

  Future<void> test_referencedThroughClosure() async {
    await assertState(tap: '() => _save()', r'''
  Future<void> ⟦_save⟧() async {
    _saving = true;
    await fetch();
  }
''');
  }

  // A bool that records an outcome is not a busy flag.
  Future<void> test_resultFlag_ok() async {
    await assertState(r'''
  Future<void> _save() async {
    final v = await fetch();
    if (!mounted) return;
    if (v > 0) setState(() => _valid = true);
  }
''');
  }

  Future<void> test_noBusyFlag_ok() async {
    await assertState(r'''
  Future<void> _save() async {
    await fetch();
  }
''');
  }

  Future<void> test_notATapHandler_ok() async {
    await assertState(tap: 'null', r'''
  Future<void> _save() async {
    setState(() => _saving = true);
    await fetch();
  }
''');
  }

  Future<void> test_syncHandler_ok() async {
    await assertState(r'''
  void _save() {
    setState(() => _saving = true);
  }
''');
  }
}
