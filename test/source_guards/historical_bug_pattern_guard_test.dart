/// Source guards for code shapes that have already shipped bugs.
///
/// Each guard scans production `lib/` sources for one textual pattern that a
/// past fix removed. A guard has two parts:
///
/// * `baseline` — per-file counts of matches that existed when the guard was
///   added. They are tolerated, not endorsed. The test fails if a file gains
///   matches, and also if a file drops below its baseline, so the number can
///   only ratchet towards zero.
/// * `exemptFiles` — files where the pattern is the sanctioned
///   implementation (for example the one helper everything else must call).
///
/// These are deliberately regex-level checks: cheap, blocking in the fast
/// lane, and free of new dependencies. Anything that needs type information
/// (mounted checks after an await, dialog-context pops, re-entrancy guards)
/// belongs in an analyzer plugin instead of here.
///
/// Comment-only lines are ignored. To keep an intentional match, add the
/// file to that guard's `baseline` with a note in the pull request rather
/// than reshaping the code to dodge the regex.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

class _Guard {
  const _Guard({
    required this.name,
    required this.pattern,
    required this.why,
    required this.instead,
    this.roots = const ['lib'],
    this.exemptFiles = const {},
    this.baseline = const {},
    this.skipWhenGroupMatched,
  });

  /// Test name; also what a failure is reported under.
  final String name;

  /// Regex matched against each file with comment-only lines blanked.
  final String pattern;

  /// The bug this shape caused, with the commits that fixed it.
  final String why;

  /// What to write instead.
  final String instead;

  /// Directories (relative to the repo root) to scan.
  final List<String> roots;

  /// Files where the pattern is the sanctioned implementation.
  final Set<String> exemptFiles;

  /// Tolerated pre-existing matches per file.
  final Map<String, int> baseline;

  /// When set, a match is ignored if this capture group participated. Used
  /// where "the safe form" is easier to capture than to exclude.
  final int? skipWhenGroupMatched;
}

const _guards = <_Guard>[
  _Guard(
    name: 'sync and data layers serialise DateTime as UTC',
    roots: ['lib/data', 'lib/core/sync'],
    pattern: r'(\.toUtc\(\)\s*)?\.toIso8601String\(\)',
    skipWhenGroupMatched: 1,
    why:
        'A local DateTime serialises without an offset, so devices in '
        'different timezones disagree about the same instant and derive '
        'different deterministic ids (4d34052e, 302112ca, 5842212a).',
    instead: 'Call .toUtc().toIso8601String(), or use the sync adapter helper.',
  ),
  _Guard(
    name: 'migrations add columns idempotently',
    pattern: r'\bmigrator\.addColumn\(',
    why:
        'A bare addColumn fails with "duplicate column" when an interrupted '
        'upgrade is retried, which leaves the app unable to open its '
        'database (202bea8d, e5443d1a).',
    instead: 'Use _addColumnIfAbsent in app_database.dart.',
    baseline: {'lib/core/database/app_database.dart': 6},
  ),
  _Guard(
    name: 'migrations create indexes idempotently',
    pattern: r'CREATE\s+(?:UNIQUE\s+)?INDEX\s+(?!IF\s+NOT\s+EXISTS)',
    why:
        'Index creation that is not idempotent breaks retried upgrades, and '
        'unique-index backstops must be safe to re-run from beforeOpen '
        '(e5443d1a, 85fff4d4).',
    instead: 'Write CREATE [UNIQUE] INDEX IF NOT EXISTS.',
    // Preceded by DROP INDEX IF EXISTS in _recreateMemberGroupPkUniqueIndex.
    baseline: {'lib/core/database/app_database.dart': 1},
  ),
  _Guard(
    name: 'SQLite constraint errors are classified in one place',
    pattern:
        r'\bon\s+SqliteException\b|\bis\s+SqliteException\b|\.resultCode\s*[!=]=',
    why:
        'The database runs in a background isolate, so the thrown type is '
        'not SqliteException, and resultCode is the low byte of the '
        'extended code. A hand-written catch never matched (81660b33, '
        '2281e188).',
    instead: 'Use the helpers in lib/core/database/sqlite_constraint.dart.',
    exemptFiles: {'lib/core/database/sqlite_constraint.dart'},
  ),
  _Guard(
    name: 'date pickers do not hard-code a recent first year',
    pattern: r'\bfirstDate:\s*DateTime\(\s*(?:19|20)\d\d\b',
    why:
        'A literal lower bound stopped people entering real history from '
        'before that year (4c09c7eb, 0f8c0755).',
    instead: 'Use a shared earliest-date constant, or derive it from the data.',
    baseline: {
      'lib/features/fronting/views/edit_sleep_sheet.dart': 1,
      'lib/features/fronting/views/start_sleep_sheet.dart': 2,
      'lib/features/fronting/widgets/add_comment_sheet.dart': 1,
      'lib/features/habits/views/complete_habit_sheet.dart': 1,
      'lib/features/members/views/add_edit_member_sheet.dart': 1,
      'lib/features/members/views/member_fronting_history_screen.dart': 1,
      'lib/features/members/widgets/field_input_widget.dart': 1,
      'lib/features/members/widgets/note_editor.dart': 1,
    },
  ),
  _Guard(
    name: 'text is split into lines CRLF-safely',
    pattern: r'''\.split\(\s*['"]\\n['"]\s*\)''',
    why:
        r"split('\n') leaves a trailing \r on every line of CRLF text, which "
        'broke line-anchored markdown parsing (0b559492, 25fe1773).',
    instead: 'Use const LineSplitter().convert(text) from dart:convert.',
    baseline: {
      'lib/features/chat/utils/chat_markdown_syntax.dart': 1,
      'lib/features/chat/widgets/chat_markdown_editing_controller.dart': 1,
      'lib/features/chat/widgets/chat_message_text.dart': 1,
      'lib/features/members/services/bio_image_layout.dart': 2,
      'lib/features/members/services/bio_markdown_segments.dart': 1,
      'lib/features/members/services/markdown_table_parser.dart': 2,
      'lib/features/members/views/note_detail_screen.dart': 1,
      'lib/features/notes/views/notes_list_screen.dart': 1,
      'lib/features/settings/views/custom_field_detail_screen.dart': 1,
      'lib/shared/widgets/markdown_editing_controller.dart': 1,
      'lib/shared/widgets/markdown_text.dart': 5,
    },
  ),
  _Guard(
    name: 'text scale goes through the Prism text scaler',
    pattern: r'\bTextScaler\.(?:linear\(|noScaling\b)',
    why:
        'Building a TextScaler by hand discarded the system accessibility '
        'text size (052c936a, 1a97b8e7).',
    instead: 'Use the helpers in lib/shared/theme/prism_text_scaler.dart.',
    exemptFiles: {'lib/shared/theme/prism_text_scaler.dart'},
  ),
  _Guard(
    name: 'no synchronous file reads or writes in app code',
    pattern:
        r'\.(?:readAsBytesSync|readAsStringSync|readAsLinesSync|'
        r'writeAsBytesSync|writeAsStringSync)\(',
    why:
        'Synchronous file I/O on the UI isolate was a repeated source of '
        'Android "not responding" reports.',
    instead: 'Use the async File APIs, or move the work to an isolate.',
  ),
  _Guard(
    name: 'file picker does not load whole files into memory',
    pattern: r'\bwithData:\s*true\b',
    why:
        'withData: true reads the entire picked file into memory and ran '
        'Android out of memory on large imports (ee239b64).',
    instead: 'Read from the returned path or stream.',
  ),
  _Guard(
    name: 'stored enum indexes are decoded defensively',
    roots: ['lib/data', 'lib/core/sync'],
    pattern: r'\.values\[',
    why:
        'Indexing Enum.values with a stored or peer-supplied integer throws '
        'on one bad row, which crashed mappers and aborted sync apply '
        '(5db47359, 2e777275).',
    instead: 'Use the decoder in lib/data/utils/enum_decoder.dart.',
    baseline: {
      'lib/data/mappers/custom_field_mapper.dart': 2,
      'lib/data/mappers/fronting_session_mapper.dart': 1,
      'lib/data/mappers/reminder_mapper.dart': 1,
    },
  ),
  _Guard(
    name: 'a missing id is not replaced with an empty string',
    pattern: r'''\b\w*[iI]d:\s*[\w.?!]+\s*\?\?\s*(?:''|"")''',
    why:
        'An empty-string id is stored as if it were real, and together with '
        'a nullable comparison it granted author permissions to nobody '
        '(038c8a2f).',
    instead: 'Keep the id nullable and handle the missing case explicitly.',
    baseline: {
      'lib/features/chat/views/create_conversation_sheet.dart': 1,
      'lib/features/settings/views/sync_settings_screen.dart': 1,
    },
  ),
  _Guard(
    name: 'family providers are autoDispose',
    pattern: r'\b\w*Provider\.family\b',
    why:
        'A family provider without autoDispose keeps one instance alive per '
        'argument for the life of the app, which leaked state and showed '
        'stale data (bbbc0df3, f4977760).',
    instead: 'Write Provider.autoDispose.family, or justify it in baseline.',
    baseline: {
      'lib/features/members/providers/custom_field_group_profile_preferences.dart':
          3,
      'lib/features/members/providers/group_display_prefs_provider.dart': 1,
      'lib/features/members/providers/member_groups_providers.dart': 4,
    },
  ),
  _Guard(
    name: 'one-shot reads of async providers wait for the value',
    pattern: r'\bref\.read\(\s*[^;]*?\)\s*\.(?:value|valueOrNull)\s*\?\?',
    why:
        'ref.read(provider).value ?? fallback reads the fallback while the '
        'provider is still loading, so checks ran against an empty list and '
        'looked like lost data (bebf84a4, 457aa7ff, c198a93e).',
    instead: 'Use await ref.read(provider.future).',
    baseline: {
      'lib/features/boards/widgets/compose_post_sheet.dart': 4,
      'lib/features/chat/providers/category_providers.dart': 1,
      'lib/features/chat/providers/chat_providers.dart': 1,
      'lib/features/chat/widgets/message_bubble.dart': 1,
      'lib/features/chat/widgets/message_input.dart': 1,
      'lib/features/habits/providers/habit_providers.dart': 2,
      'lib/features/habits/views/habits_list_screen.dart': 1,
      'lib/features/members/providers/bio_image_providers.dart': 1,
      'lib/features/members/providers/member_groups_providers.dart': 1,
      'lib/features/members/utils/member_search_groups.dart': 2,
    },
  ),
];

bool _isGenerated(String path) =>
    path.endsWith('.g.dart') || path.endsWith('.freezed.dart');

/// Blanks comment-only lines while keeping line numbers stable.
String _withoutCommentLines(String source) => source
    .split('\n')
    .map((line) => line.trimLeft().startsWith('//') ? '' : line)
    .join('\n');

void main() {
  final sources = <String, String>{};

  String sourceOf(File file) {
    final path = file.path.replaceAll('\\', '/');
    return sources[path] ??= _withoutCommentLines(file.readAsStringSync());
  }

  for (final guard in _guards) {
    test(guard.name, () {
      final regex = RegExp(guard.pattern);
      final found = <String, List<int>>{};

      for (final root in guard.roots) {
        final dir = Directory(root);
        expect(
          dir.existsSync(),
          isTrue,
          reason:
              'Source guards run from the app repo root; "$root" was not '
              'found under ${Directory.current.path}.',
        );
        final files = dir
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'));
        for (final file in files) {
          final path = file.path.replaceAll('\\', '/');
          if (_isGenerated(path) || guard.exemptFiles.contains(path)) continue;

          final source = sourceOf(file);
          for (final match in regex.allMatches(source)) {
            final skipGroup = guard.skipWhenGroupMatched;
            if (skipGroup != null && match.group(skipGroup) != null) continue;
            final line = '\n'.allMatches(source.substring(0, match.start));
            (found[path] ??= []).add(line.length + 1);
          }
        }
      }

      final overBaseline = <String>[
        for (final entry in found.entries)
          if (entry.value.length > (guard.baseline[entry.key] ?? 0))
            '${entry.key} lines ${entry.value.join(', ')}: '
                '${entry.value.length} found, '
                '${guard.baseline[entry.key] ?? 0} tolerated',
      ];
      final staleBaseline = <String>[
        for (final entry in guard.baseline.entries)
          if ((found[entry.key]?.length ?? 0) < entry.value)
            '${entry.key}: ${found[entry.key]?.length ?? 0} found, '
                '${entry.value} tolerated',
      ];

      expect(
        overBaseline,
        isEmpty,
        reason:
            '${guard.why}\n${guard.instead}\n\n'
            'New matches:\n  ${overBaseline.join('\n  ')}',
      );
      expect(
        staleBaseline,
        isEmpty,
        reason:
            'A tolerated match was removed. Lower this guard\'s baseline so '
            'it keeps ratcheting towards zero:\n  '
            '${staleBaseline.join('\n  ')}',
      );
    });
  }
}
