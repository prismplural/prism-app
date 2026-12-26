import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:prism_plurality/core/database/app_database.dart';
import 'package:prism_plurality/core/sync/sync_schema.dart';

/// Parity between the real Drift schema, [prismSyncSchema] and the mappers in
/// `lib/data/mappers/`.
///
/// `sync_schema_parity_test.dart` already ties the sync schema to the adapter
/// (`toSyncFields`) and to the repository field maps. Both start from the sync
/// schema, so neither notices a table or column that exists in Drift and was
/// never added to the sync schema, and neither looks at the mappers. This file
/// starts from `db.allTables`:
///  * every table is a synced entity, or listed as local-only;
///  * every column of a synced table is a synced field, or listed as
///    local-only (and every synced field is a real column);
///  * every column of a table with a mapper is read by `toDomain` and written
///    by `toCompanion`, or listed as not mapped.
/// Each list entry carries its reason.

/// Tables that are not synced entities.
const _localOnlyTables = <String, String>{
  'sleep_sessions': 'legacy table; sleep is synced as fronting_sessions rows',
  'plural_kit_sync_state': 'per-device PluralKit link state and token cursor',
  'sync_quarantine': 'per-device diagnostics for rejected remote fields',
  'sync_op_outbox': 'per-device durable queue of outgoing sync ops',
  'sync_migration_repairs': 'per-device repair queue for migration rewrites',
  'pk_group_sync_aliases': 'per-device PluralKit group id redirects',
  'pk_group_entry_deferred_sync_ops': 'per-device queue of deferred ops',
  'pk_identity_sync_aliases': 'per-device PluralKit identity redirects',
  'sharing_requests': 'per-device inbox of pending friend requests',
  'sp_sync_state': 'per-device Simply Plural import bookkeeping',
  'sp_id_map': 'per-device Simply Plural id mapping from imports',
  'pk_mapping_state': 'per-device PluralKit mapping decisions',
  'upload_queue_entries': 'per-device media upload queue',
  'missing_media': 'per-device media re-fetch queue',
};

/// Columns of synced tables that are not synced fields. Primary keys are
/// skipped automatically (the entity id travels outside the field map).
const _localOnlyColumns = <String, Map<String, String>>{
  'members': {'delete_intent_epoch': 'local PluralKit delete-push bookkeeping'},
  'fronting_sessions': {
    'co_fronter_ids': 'legacy pre-per-member-fronting column, never synced',
    'delete_intent_epoch': 'local PluralKit delete-push bookkeeping',
  },
  'member_groups': {
    'sync_suppressed': 'local PluralKit group-sync state',
    'suspected_pk_group_uuid': 'local PluralKit group-sync state',
    'sync_generation': 'local PluralKit group-sync state',
  },
  'member_group_entries': {
    'pending_pk_op': 'local PluralKit group-sync state',
    'created_at': 'local-only recency stamp (see the table definition)',
    'sync_generation': 'local PluralKit group-sync state',
  },
  'system_settings': {
    'has_completed_onboarding': _deviceSetting,
    'gif_consent_state': _deviceSetting,
    'font_scale': _deviceSetting,
    'font_family': _deviceSetting,
    'pin_lock_enabled': _deviceSetting,
    'biometric_lock_enabled': _deviceSetting,
    'auto_lock_delay_seconds': _deviceSetting,
    'display_font_in_app_bar': _deviceSetting,
    'previous_accent_color_hex': _deviceSetting,
    'default_sleep_quality': _deviceSetting,
    'pending_fronting_migration_mode': 'per-device migration state machine',
    'pending_fronting_migration_cleanup_substate':
        'per-device migration state machine',
    'members_list_view_mode': _deviceSetting,
    'members_grouped_default_state': _deviceSetting,
    'members_folder_member_visibility': _deviceSetting,
    'members_show_pronouns': _deviceSetting,
    'members_show_front_buttons': _deviceSetting,
    'members_show_groups': _deviceSetting,
    'members_front_button_behavior': _deviceSetting,
  },
};

/// Baseline when this test was added: these settings columns were not in
/// prismSyncSchema. Recorded as per-device settings; not each one was checked
/// against a written decision.
const _deviceSetting = 'per-device setting, not in prismSyncSchema (baseline)';

/// Synced entities with no mapper in `lib/data/mappers/`.
const _noMapper = <String, String>{
  'app_preference_values': 'key/value rows read and written through the DAO',
  'member_profile_preference_values':
      'key/value rows read and written through the DAO',
  'plural_port_unsupported': 'opaque preserved chunks; no domain model',
};

/// Columns (by Dart getter name) no mapper has to carry.
const _notMappedAnywhere = <String, String>{
  'isDeleted':
      'tombstone flag; set by repository delete paths and filtered in '
      'queries, not carried on most domain models',
};

/// Columns (by Dart getter name) a table's mapper deliberately skips.
const _notMapped = <String, Map<String, String>>{
  'fronting_sessions': {
    'coFronterIds': 'legacy column, no longer on the domain model',
    'pkMemberIdsJson': 'legacy transitional column (see sync_schema.dart)',
  },
  'members': {
    'boardLastReadAt': 'updated in isolation; not on the domain Member',
  },
  'member_groups': {
    'pluralkitId': _pkGroupState,
    'pluralkitUuid': _pkGroupState,
    'lastSeenFromPkAt': _pkGroupState,
    'syncSuppressed': _pkGroupState,
    'suspectedPkGroupUuid': _pkGroupState,
    'syncGeneration': _pkGroupState,
  },
  'member_group_entries': {
    'pkGroupUuid': _pkGroupState,
    'pkMemberUuid': _pkGroupState,
    'pendingPkOp': _pkGroupState,
    'createdAt': 'set by the database default; not on the domain entry',
    'syncGeneration': _pkGroupState,
  },
  'poll_options': {
    'pollId': 'supplied by the parent poll, not a PollOption property',
  },
  'poll_votes': {
    'pollOptionId': 'supplied by the parent option, not a PollVote property',
  },
  'system_settings': {
    'id': 'singleton row id, fixed by the repository',
    'pendingFrontingMigrationMode': 'owned by the fronting migration service',
    'pendingFrontingMigrationCleanupSubstate':
        'owned by the fronting migration service',
  },
};

const _pkGroupState =
    'PluralKit group-sync state, written by the PK group services through '
    'the DAO; not on the domain model';

void main() {
  late AppDatabase db;
  final entities =
      ((jsonDecode(prismSyncSchema) as Map<String, dynamic>)['entities']
              as Map<String, dynamic>)
          .map(
            (name, value) => MapEntry(
              name,
              ((value as Map<String, dynamic>)['fields']
                      as Map<String, dynamic>)
                  .keys
                  .toSet(),
            ),
          );

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('every Drift table is a synced entity or listed as local-only', () {
    final tables = db.allTables.map((t) => t.actualTableName).toSet();
    expect(
      tables.difference({...entities.keys, ..._localOnlyTables.keys}),
      isEmpty,
      reason:
          'Tables that are not in prismSyncSchema. Add the entity (schema, '
          'adapter, bootstrap, repository field map), or add the table to '
          '_localOnlyTables with the reason it stays on the device.',
    );
    expect(
      entities.keys.toSet().difference(tables),
      isEmpty,
      reason: 'prismSyncSchema entities with no Drift table.',
    );
    expect(
      _localOnlyTables.keys.where(
        (t) => !tables.contains(t) || entities.containsKey(t),
      ),
      isEmpty,
      reason: 'Stale _localOnlyTables entries.',
    );
  });

  test('every column of a synced table is synced or listed as local-only', () {
    final unsynced = <String>[];
    final notAColumn = <String>[];
    final stale = <String>[];

    for (final table in db.allTables) {
      final name = table.actualTableName;
      final fields = entities[name];
      if (fields == null) continue;
      final primaryKey = table.$primaryKey.map((c) => c.$name).toSet();
      final columns = table.$columns.map((c) => c.$name).toSet();
      final localOnly = _localOnlyColumns[name] ?? const {};

      for (final column in columns.difference(primaryKey)) {
        if (fields.contains(column)) {
          if (localOnly.containsKey(column)) stale.add('$name.$column');
        } else if (!localOnly.containsKey(column)) {
          unsynced.add('$name.$column');
        }
      }
      notAColumn.addAll(
        fields.difference(columns).map((field) => '$name.$field'),
      );
      stale.addAll(
        localOnly.keys
            .where((c) => !columns.contains(c))
            .map((c) => '$name.$c'),
      );
    }
    stale.addAll(_localOnlyColumns.keys.where((t) => !entities.containsKey(t)));

    expect(
      unsynced,
      isEmpty,
      reason:
          'Columns on synced tables that are not in prismSyncSchema, so they '
          'never reach other devices. Add the field to the schema, adapter '
          'and repository field map, or add the column to _localOnlyColumns '
          'with the reason it stays on the device.',
    );
    expect(
      notAColumn,
      isEmpty,
      reason: 'prismSyncSchema fields with no Drift column of that name.',
    );
    expect(stale, isEmpty, reason: 'Stale _localOnlyColumns entries.');
  });

  test('mappers read and write every column, or the column is listed', () {
    final byCompanion = {
      for (final table in db.allTables) _companionName(table): table,
    };
    final mapped = <String>{};
    final problems = <String>[];
    final stale = <String>[];

    final files =
        Directory('lib/data/mappers')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('_mapper.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);

    for (final file in files) {
      final source = file.readAsStringSync();
      for (final m in RegExp(
        r'(\w+)Companion\s+toCompanion\(',
      ).allMatches(source)) {
        final table = byCompanion['${m.group(1)}Companion'];
        if (table == null) {
          problems.add('${file.path}: unknown companion ${m.group(0)}');
          continue;
        }
        final name = table.actualTableName;
        mapped.add(name);
        final row = RegExp(
          r'toDomain\(\s*[\w.]+\s+(\w+)',
        ).firstMatch(source)?.group(1);
        final writes = source.substring(m.end);
        final skipped = _notMapped[name] ?? const {};

        for (final column in table.$columns) {
          final getter = _camel(column.$name);
          final read =
              row != null && RegExp('\\b$row\\.$getter\\b').hasMatch(source);
          final written = RegExp('\\b$getter:').hasMatch(writes);
          if (read && written) {
            if (skipped.containsKey(getter)) stale.add('$name.$getter');
            continue;
          }
          if (skipped.containsKey(getter) ||
              _notMappedAnywhere.containsKey(getter)) {
            continue;
          }
          problems.add(
            '$name.$getter (${file.path}): '
            '${read ? '' : 'not read by toDomain; '}'
            '${written ? '' : 'not written by toCompanion'}',
          );
        }
        final getters = table.$columns.map((c) => _camel(c.$name)).toSet();
        stale.addAll(
          skipped.keys
              .where((g) => !getters.contains(g))
              .map((g) => '$name.$g'),
        );
      }
    }

    expect(
      problems,
      isEmpty,
      reason:
          'Columns a mapper drops, so the value is lost between the database '
          'and the domain model. Map the column both ways, or add it to '
          '_notMapped with the reason.\n${problems.join('\n')}',
    );
    expect(stale, isEmpty, reason: 'Stale _notMapped entries.');
    expect(
      entities.keys.toSet().difference({...mapped, ..._noMapper.keys}),
      isEmpty,
      reason:
          'Synced entities with no mapper in lib/data/mappers. Add one, or '
          'add the entity to _noMapper with the reason.',
    );
    expect(
      _noMapper.keys.where(mapped.contains),
      isEmpty,
      reason: 'Stale _noMapper entries.',
    );
  });
}

/// `$MembersTable` → `MembersCompanion`.
String _companionName(TableInfo<Table, dynamic> table) {
  var name = table.runtimeType.toString();
  if (name.startsWith(r'$')) name = name.substring(1);
  if (name.endsWith('Table')) name = name.substring(0, name.length - 5);
  return '${name}Companion';
}

String _camel(String snake) {
  final parts = snake.split('_');
  return parts.first +
      parts.skip(1).map((p) => p[0].toUpperCase() + p.substring(1)).join();
}
