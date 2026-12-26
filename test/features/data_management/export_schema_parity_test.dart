import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:prism_plurality/core/sync/sync_schema.dart';

/// Parity between [prismSyncSchema] and the backup format.
///
/// Every field of every synced entity must travel through a backup:
///  1. declared on the entity's `V1*` class in `export_models.dart`,
///  2. written by that class's `toJson` and read by its `fromJson`,
///  3. set where `data_export_service.dart` builds the `V1*` object,
///  4. read somewhere in `data_import_service.dart`,
/// or be listed below as not exported, with the reason.
///
/// Check 4 is the weakest: the importer is one long function, so it only asks
/// that `.fieldName` appears in the file. It catches a new, distinctively
/// named field that the importer never reads; it cannot catch one that shares
/// a name with a field another entity already reads.
///
/// Known gaps are kept apart from exemptions: an exemption is a decision, a
/// known gap is data a backup silently loses today.
const _modelsPath = 'lib/features/data_management/models/export_models.dart';
const _exportPath =
    'lib/features/data_management/services/data_export_service.dart';
const _importPath =
    'lib/features/data_management/services/data_import_service.dart';

/// Synced entity → the `V1*` class that carries it in a backup.
const _exportClass = <String, String>{
  'members': 'V1Headmate',
  'fronting_sessions': 'V1FrontSession',
  'conversations': 'V1Conversation',
  'chat_messages': 'V1Message',
  'system_settings': 'V1SystemSettings',
  'app_preference_values': 'V1AppPreference',
  'polls': 'V1Poll',
  'poll_options': 'V1PollOption',
  'poll_votes': 'V1PollVote',
  'habits': 'V1Habit',
  'habit_completions': 'V1HabitCompletion',
  'member_groups': 'V1MemberGroup',
  'member_group_entries': 'V1MemberGroupEntry',
  'custom_fields': 'V1CustomField',
  'custom_field_values': 'V1CustomFieldValue',
  'notes': 'V1Note',
  'front_session_comments': 'V1FrontSessionComment',
  'conversation_categories': 'V1ConversationCategory',
  'reminders': 'V1Reminder',
  'friends': 'V1Friend',
  'media_attachments': 'V1MediaAttachment',
  'member_board_posts': 'V1MemberBoardPost',
};

/// Synced entities that are exported without a `V1*` class. `marker` must
/// appear in both the export and the import service.
const _exportedWithoutClass = <String, ({String marker, String reason})>{
  'plural_port_unsupported': (
    marker: 'pluralPortArchives',
    reason: 'exported as whole PluralPort documents, not as table rows',
  ),
};

/// KNOWN GAPS: synced entities a backup does not contain at all.
const _knownGapEntities = <String, String>{
  'member_profile_preference_values':
      'per-member profile preferences are synced but not in the backup; a '
      'restore loses them',
};

/// Schema field → backup field, where the names differ.
const _renamed = <String, Map<String, String>>{
  'members': {'bio': 'notes', 'avatar_image_data': 'profilePhotoData'},
  'fronting_sessions': {'member_id': 'headmateId'},
  'poll_options': {'option_text': 'text'},
};

/// Fields no entity exports unless its class declares them.
const _notExportedAnywhere = <String, String>{
  'is_deleted':
      'backups carry live rows; only entities whose class declares isDeleted '
      'export tombstones',
};

/// Fields deliberately left out of the backup.
const _notExported = <String, Map<String, String>>{
  'members': {
    'delete_push_started_at': 'in-flight PluralKit delete-push marker',
    'create_push_started_at': 'in-flight PluralKit create-push marker',
  },
  'fronting_sessions': {
    'delete_push_started_at': 'in-flight PluralKit delete-push marker',
  },
  'poll_votes': {
    'poll_option_id':
        'votes are nested under their option (V1PollOption.votes)',
  },
  'friends': {
    'pairwise_secret':
        'cryptographic secret; the export omits friend secrets, as it does '
        'for shared_secret_hex',
  },
};

/// KNOWN GAPS: synced fields a backup silently drops.
const _knownGapFields = <String, Map<String, String>>{
  'member_groups': {
    'pluralkit_id': 'restore loses the PluralKit link of a group',
    'pluralkit_uuid': 'restore loses the PluralKit link of a group',
    'last_seen_from_pk_at': 'restore loses PluralKit group sync bookkeeping',
  },
  'member_group_entries': {
    'pk_group_uuid': 'restore loses the PluralKit identity of a membership',
    'pk_member_uuid': 'restore loses the PluralKit identity of a membership',
  },
  'friends': {
    'pinned_identity':
        'not a secret as far as this test can tell, but not exported; needs a '
        'decision (exempt it or export it)',
  },
};

/// Backup fields the importer reads through a decoding getter instead.
const _importReadsVia = <String, Map<String, String>>{
  'V1Headmate': {
    'profilePhotoData': 'avatarImageData',
    'profileHeaderImageData': 'profileHeaderImageBytes',
    'pkBannerImageData': 'pkBannerImageBytes',
  },
  'V1MemberGroup': {'avatarImageData': 'avatarImageBytes'},
};

/// Backup fields the importer deliberately does not read.
const _importIgnores = <String, Map<String, String>>{
  'V1Friend': {
    'sharedSecretHex': 'export always writes null; import never restores it',
  },
};

void main() {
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
  final models = File(_modelsPath).readAsStringSync();
  final exporter = File(_exportPath).readAsStringSync();
  final importer = File(_importPath).readAsStringSync();

  test('every synced entity is in the backup, or listed as not exported', () {
    final accounted = {
      ..._exportClass.keys,
      ..._exportedWithoutClass.keys,
      ..._knownGapEntities.keys,
    };
    expect(
      entities.keys.toSet().difference(accounted),
      isEmpty,
      reason:
          'Synced entities with no backup model. Add a V1* class and wire it '
          'into export and import, or list the entity with a reason.',
    );
    expect(
      accounted.difference(entities.keys.toSet()),
      isEmpty,
      reason: 'Entries for entities that are no longer in prismSyncSchema.',
    );
    for (final entry in _exportedWithoutClass.entries) {
      expect(exporter, contains(entry.value.marker), reason: entry.key);
      expect(importer, contains(entry.value.marker), reason: entry.key);
    }
  });

  test('every synced field is exported and imported, or listed', () {
    final problems = <String>[];
    final stale = <String>[];

    for (final entry in _exportClass.entries) {
      final entity = entry.key;
      final className = entry.value;
      final body = _classBody(models, className);
      final declared = RegExp(
        r'^  final [\w<>?, ]+ (\w+);',
        multiLine: true,
      ).allMatches(body).map((m) => m.group(1)!).toSet();
      final toJsonKeys = RegExp(
        r"'(\w+)':",
      ).allMatches(body).map((m) => m.group(1)!).toSet();
      final fromJsonKeys = RegExp(
        r"json\['(\w+)'\]",
      ).allMatches(body).map((m) => m.group(1)!).toSet();
      final constructed = _namedArguments(exporter, className);

      final notExported = _notExported[entity] ?? const {};
      final knownGaps = _knownGapFields[entity] ?? const {};
      final renamed = _renamed[entity] ?? const {};

      for (final field in entities[entity]!) {
        final name = renamed[field] ?? _camel(field);
        final where = '$entity.$field ($className.$name)';
        final listed =
            notExported.containsKey(field) || knownGaps.containsKey(field);

        if (!declared.contains(name)) {
          if (!listed && !_notExportedAnywhere.containsKey(field)) {
            problems.add('$where: not declared in $_modelsPath');
          }
          continue;
        }
        if (listed) {
          stale.add('$entity.$field');
          continue;
        }
        if (!toJsonKeys.contains(name)) {
          problems.add('$where: not written by toJson');
        }
        if (!fromJsonKeys.contains(name)) {
          problems.add('$where: not read by fromJson');
        }
        if (!constructed.contains(name)) {
          problems.add('$where: not set where $_exportPath builds $className');
        }
        final ignores = _importIgnores[className] ?? const {};
        final readAs = _importReadsVia[className]?[name] ?? name;
        if (!ignores.containsKey(name) &&
            !RegExp('\\.$readAs\\b').hasMatch(importer)) {
          problems.add('$where: .$readAs is never read in $_importPath');
        }
      }

      for (final field in {
        ...notExported.keys,
        ...knownGaps.keys,
        ...renamed.keys,
      }) {
        if (!entities[entity]!.contains(field)) stale.add('$entity.$field');
      }
    }

    expect(
      problems,
      isEmpty,
      reason:
          'Synced fields that a backup export/import would lose. Carry them '
          'through all four places named in this file\'s header, or add them '
          'to _notExported with the reason.\n${problems.join('\n')}',
    );
    expect(
      stale,
      isEmpty,
      reason:
          'Listed as not exported, renamed or a known gap, but the field is '
          'now exported or no longer in the schema. Remove the entry.',
    );
  });
}

String _camel(String snake) {
  final parts = snake.split('_');
  return parts.first +
      parts.skip(1).map((p) => p[0].toUpperCase() + p.substring(1)).join();
}

String _classBody(String source, String className) {
  final start = source.indexOf('class $className {');
  if (start < 0) fail('class $className not found in $_modelsPath');
  final next = source.indexOf('\nclass ', start + 1);
  return source.substring(start, next < 0 ? source.length : next);
}

/// Named arguments of every `ClassName(...)` construction in [source].
Set<String> _namedArguments(String source, String className) {
  final names = <String>{};
  for (final m in RegExp('\\b$className\\(').allMatches(source)) {
    var depth = 1;
    var i = m.end;
    final start = i;
    while (i < source.length && depth > 0) {
      final c = source[i];
      if (c == '(') depth++;
      if (c == ')') depth--;
      i++;
    }
    names.addAll(
      RegExp(
        r'\b(\w+):',
      ).allMatches(source.substring(start, i)).map((m) => m.group(1)!),
    );
  }
  return names;
}
