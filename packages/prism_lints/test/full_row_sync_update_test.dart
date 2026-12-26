import 'package:prism_lints/src/rules/full_row_sync_update.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(FullRowSyncUpdateTest);
  });
}

@reflectiveTest
class FullRowSyncUpdateTest extends MarkedRuleTest {
  @override
  void setUp() {
    rule = FullRowSyncUpdate();
    super.setUp();
  }

  Future<void> assertRepo(String members) => assertMarked('''
class Repo with SyncRecordMixin {
  Map<String, dynamic> _groupFields(Object row) => {'name': 'n'};
  Map<String, dynamic> _groupFieldsFromRow(Object row) => {'name': 'n'};
$members
}
''');

  // 94f5d950: drift_member_groups_repository.dart before the fix.
  Future<void> test_fieldsHelperDirect() async {
    await assertRepo(r'''
  Future<void> update(Object row) async {
    await syncRecordUpdate('member_groups', 'id', ⟦_groupFields(row)⟧);
  }
''');
  }

  Future<void> test_fieldsHelperViaLocal() async {
    await assertRepo(r'''
  Future<void> update(Object row) async {
    final fields = _groupFields(row);
    await syncRecordUpdate('member_groups', 'id', ⟦fields⟧);
  }
''');
  }

  // 1bdef5a0 after the fix.
  Future<void> test_diffedPatch_ok() async {
    await assertRepo(r'''
  Future<void> update(Object before, Object after) async {
    final changed = diffSyncFields(
      _groupFieldsFromRow(before),
      _groupFields(after),
    );
    await syncRecordUpdate('member_groups', 'id', changed);
  }
''');
  }

  // 94f5d950 after the fix.
  Future<void> test_literalPatch_ok() async {
    await assertRepo(r'''
  Future<void> promote() async {
    await syncRecordUpdate(
      'member_groups',
      'id',
      const <String, dynamic>{'parent_group_id': null},
    );
  }
''');
  }

  // 3573d338: a revive patch that re-emits `is_deleted: false`.
  Future<void> test_isDeletedInPatch() async {
    await assertRepo(r'''
  Future<void> revive(bool deleted) async {
    await syncRecordUpdate('entries', 'id', {
      'group_id': 'g',
      ⟦'is_deleted': false⟧,
    });
    await syncRecordUpdate('entries', 'id', {⟦'is_deleted': deleted⟧});
    final patch = {'is_deleted': false};
    await syncRecordUpdate('entries', 'id', ⟦patch⟧);
  }
''');
  }

  Future<void> test_softDeleteLiteralTrue_ok() async {
    await assertRepo(r'''
  Future<void> softDelete() async {
    await syncRecordUpdate('posts', 'id', {'is_deleted': true});
  }
''');
  }

  Future<void> test_createWithFullRow_ok() async {
    await assertRepo(r'''
  Future<void> create(Object row) async {
    await syncRecordCreate('member_groups', 'id', _groupFields(row));
  }
''');
  }
}
