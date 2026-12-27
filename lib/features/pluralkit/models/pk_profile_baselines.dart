import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:prism_plurality/domain/models/member.dart' as domain;
import 'package:prism_plurality/features/pluralkit/models/pk_models.dart';

/// Profile fields people commonly write differently in Prism and PluralKit.
/// [key] matches the PluralKit payload key.
enum PkBaselineField {
  pronouns('pronouns'),
  description('description'),
  birthday('birthday'),
  color('color');

  const PkBaselineField(this.key);
  final String key;

  /// Prism's value, normalized for comparison; null means unset.
  String? localValue(domain.Member m) => switch (this) {
    pronouns => _text(m.pronouns),
    description => _text(m.bio),
    birthday => _text(m.birthday)?.trim(),
    color => m.customColorEnabled ? _color(m.customColorHex) : null,
  };

  /// PluralKit's value, normalized for comparison; null means unset.
  String? pkValue(PKMember m) => switch (this) {
    pronouns => _text(m.pronouns),
    description => _text(m.description),
    birthday => _text(m.birthday)?.trim(),
    color => _color(m.color),
  };

  static String? _text(String? v) => v == null || v.trim().isEmpty ? null : v;

  static String? _color(String? v) {
    final c = _text(v)?.trim().toLowerCase();
    return c != null && c.startsWith('#') ? c.substring(1) : c;
  }
}

/// Remembers, per member and field, the value Prism and PluralKit last agreed
/// on, so a sync can tell "PluralKit changed" from "someone wrote this in
/// Prism" and never replaces the latter.
///
/// Device-local, stored under a reserved key in `fieldSyncConfig`. Only a hash
/// of each value is kept. [_kept] marks a field whose two sides deliberately
/// differ: it is neither pulled nor pushed (except in push-only mode) until the
/// sides match again or the Prism value is cleared.
class PkProfileBaselines {
  PkProfileBaselines._(this._entries);

  factory PkProfileBaselines.parse(String? fieldSyncConfig) {
    final entries = <String, Map<String, String>>{};
    final stored = _decode(fieldSyncConfig)[configKey];
    if (stored is Map<String, dynamic>) {
      for (final MapEntry(:key, :value) in stored.entries) {
        if (value is! Map<String, dynamic>) continue;
        entries[key] = {
          for (final e in value.entries)
            if (e.value is String) e.key: e.value as String,
        };
      }
    }
    return PkProfileBaselines._(entries);
  }

  static const configKey = '__profile_baselines__';
  static const _kept = 'kept';

  final Map<String, Map<String, String>> _entries;
  final _touched = <String>{};
  final _pendingPulls = <String, Map<PkBaselineField, String>>{};

  bool get hasChanges => _touched.isNotEmpty;

  /// True when [field] held a value both sides agreed on, PluralKit still has
  /// it, and Prism no longer does: someone cleared it here. A field Prism never
  /// had a value for, or one PluralKit has changed since, doesn't count.
  bool isClearedLocally(
    PkBaselineField field,
    domain.Member local,
    PKMember pk,
  ) {
    final pkValue = field.pkValue(pk);
    return field.localValue(local) == null &&
        pkValue != null &&
        _entries[local.id]?[field.key] == _hash(pkValue);
  }

  /// Whether [field] is empty in Prism although both sides last agreed on a
  /// value. Only a hint: PluralKit may have changed since, so check
  /// [isClearedLocally] against its current value before clearing it there.
  bool mayBeClearedLocally(PkBaselineField field, domain.Member local) {
    final entry = _entries[local.id]?[field.key];
    return field.localValue(local) == null &&
        entry != null &&
        entry != _kept &&
        entry != _hash(null);
  }

  /// Whether a pull should write PluralKit's value for [field]. The outcome only
  /// counts once [commitPull] confirms the member was saved: recording it for a
  /// write that failed would make the old Prism value look like a new edit.
  bool shouldPull(PkBaselineField field, domain.Member local, PKMember pk) {
    // Don't bring back what was just cleared. The baseline stays, so a later
    // change on PluralKit is still pulled and a pending clear is still pushed.
    if (isClearedLocally(field, local, pk)) return false;
    final localValue = field.localValue(local);
    final pkValue = field.pkValue(pk);
    final accept =
        localValue == pkValue ||
        localValue == null ||
        _entries[local.id]?[field.key] == _hash(localValue);
    // Prism doesn't follow a cleared colour. Leaving the baseline alone keeps
    // the field "unchanged in Prism", so it isn't pushed back either.
    if (accept && field == PkBaselineField.color && pkValue == null) {
      return false;
    }
    (_pendingPulls[local.id] ??= {})[field] = accept ? _hash(pkValue) : _kept;
    return accept && localValue != pkValue;
  }

  /// Record the decisions [shouldPull] made for [memberId], once saved.
  void commitPull(String memberId) {
    _pendingPulls
        .remove(memberId)
        ?.forEach((field, value) => _set(memberId, field, value));
  }

  /// Record both sides after linking without changing either one.
  /// [onlyIfAbsent] leaves already tracked fields alone. Without
  /// [keepDifferences], fields that differ stay untracked.
  void recordLink(
    domain.Member local,
    PKMember pk, {
    bool onlyIfAbsent = false,
    bool keepDifferences = true,
  }) {
    for (final field in PkBaselineField.values) {
      if (onlyIfAbsent && _entries[local.id]?[field.key] != null) continue;
      final localValue = field.localValue(local);
      final pkValue = field.pkValue(pk);
      if (localValue == pkValue) {
        _set(local.id, field, _hash(pkValue));
      } else if (keepDifferences && localValue != null) {
        _set(local.id, field, _kept);
      }
    }
  }

  bool isKept(String memberId, PkBaselineField field) =>
      _entries[memberId]?[field.key] == _kept;

  /// True when Prism's value is what both sides last agreed on, so any
  /// difference was made on PluralKit.
  bool isUnchangedLocally(PkBaselineField field, domain.Member local) =>
      _entries[local.id]?[field.key] == _hash(field.localValue(local));

  /// Record that PluralKit accepted Prism's values for [payloadKeys]. Leave out
  /// fields the push dropped (see `onFieldSkipped`): PluralKit still has its old
  /// value, and the next pull would write that over the Prism text.
  /// [clearedKeys] are the fields the push emptied on PluralKit.
  void recordPushed(
    domain.Member local,
    Set<String> payloadKeys, {
    Set<String> clearedKeys = const {},
  }) {
    for (final field in PkBaselineField.values) {
      final value = field.localValue(local);
      if (clearedKeys.contains(field.key) ||
          (value != null && payloadKeys.contains(field.key))) {
        _set(local.id, field, _hash(value));
      }
    }
  }

  /// Overlay the members changed here onto [fieldSyncConfig], preserving
  /// everything else in it.
  String mergeInto(String? fieldSyncConfig) {
    final json = _decode(fieldSyncConfig);
    final stored = json[configKey];
    json[configKey] = {
      if (stored is Map<String, dynamic>) ...stored,
      for (final id in _touched) id: _entries[id],
    };
    return jsonEncode(json);
  }

  void _set(String memberId, PkBaselineField field, String value) {
    final fields = _entries[memberId] ??= {};
    if (fields[field.key] == value) return;
    fields[field.key] = value;
    _touched.add(memberId);
  }

  static String _hash(String? value) => value == null
      ? 'unset'
      : sha256.convert(utf8.encode(value)).toString().substring(0, 16);

  static Map<String, dynamic> _decode(String? json) {
    if (json == null || json.isEmpty) return {};
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return {};
  }
}
