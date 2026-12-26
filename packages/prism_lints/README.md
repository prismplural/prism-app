# prism_lints

Analyzer plugin with Prism-specific rules. Each rule comes from a bug that was
fixed more than once in this app; the fix commits are named in the rule's doc
comment and its tests.

| Rule | Flags |
| --- | --- |
| `dialog_pop_with_caller_context` | Inside the arguments of `PrismDialog.show`, `PrismSheet.show`, `showDialog`, `showGeneralDialog` or `showDetailSideSheet`: `Navigator.of(x)`, `Navigator.pop(x)` or `x.pop()` where `x` is the context the dialog was opened from. |
| `set_state_after_await` | `setState()` in a `State` after an `await` with no `mounted` check between. |
| `notifier_state_after_await` | `state = ...` in a Riverpod notifier after an `await` (including `state = await ...`) with no `ref.mounted` check between. |
| `sync_emission_in_transaction` | `syncRecordCreate/Update/Delete`, `triggerOutboxDrain` or an `ffi.*` call lexically inside a closure passed to `transaction(...)`. |
| `mutation_runner_without_on_committed` | `MutationRunner.forDatabase(...)` without `onCommitted:`. |
| `full_row_sync_update` | `syncRecordUpdate(table, id, x)` where `x` is a `_*Fields(...)` call (or a local initialised from one), or a map literal with an `'is_deleted'` key other than a literal `true`. |
| `async_tap_without_reentry_guard` | An async `State` method used from `onPressed:`/`onTap:` that raises a bool busy flag without first returning when it is set, or raises it only after its first `await`. |

The rules run on files under `lib/` only.

## Running

The plugin is enabled by the `plugins:` section of the app's
`analysis_options.yaml`. The analysis server resolves and compiles it on first
use (it needs network access to pub.dev once) and caches the result under
`~/.dartServer/.plugin_manager`.

```bash
dart analyze          # from the app root; reports the rules
```

Two things to know on Flutter 3.44.1 / Dart 3.12.1:

- `flutter analyze` stops as soon as the server's own analysis is done and
  does not wait for plugins, so it usually prints none of these rules. Use
  `dart analyze` where the rules must be enforced.
- Run `dart analyze` from the app root with no path, or with a file path.
  Given a sub-directory (`dart analyze lib`) the plugin is not loaded.

Suppress a single report with `// ignore: prism_lints/<rule>`.

## Severity

Each rule's severity is set in `lib/src/severities.dart`. A rule with no hits
in `lib/` is a warning; a rule that still has hits is an info until they are
cleared.

## Tests

```bash
cd packages/prism_lints
dart pub get
dart test
```

The tests resolve small sources against stand-in declarations in
`test/support.dart`; the rules match Flutter, Riverpod and Prism APIs by name.
