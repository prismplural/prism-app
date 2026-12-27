import 'pluralport_bundle.dart';
import 'pluralport_mapper.dart';

/// Removes originals of the avatars and banners Prism now stores itself from an
/// import archive, so each one isn't kept (and backed up, and synced) twice.
///
/// An original goes only when Prism took its image from it and nothing else in
/// the file refers to it. Everything Prism has no place for stays. The archive
/// records what it dropped:
///
/// - `droppedImages`: `collection/nativeId/field` keys whose image the exporter
///   reads from live data.
/// - `importedImages`: the same keys mapped to the SHA-256 of the source image,
///   so importing the file again recognizes an image Prism already took, even
///   if it was changed or removed here since.
class PluralPortImportedImages {
  PluralPortImportedImages._();

  static const systemKey = 'systemSettings';
  static const _pkBanner = 'pk_banner_asset_id';

  /// Portable image reference -> native image field, per source collection.
  static const fields = {
    'members': {
      'avatar_asset_id': 'profilePhotoData',
      'banner_asset_id': 'profileHeaderImageData',
      _pkBanner: 'pkBannerImageData',
    },
    'groups': {'avatar_asset_id': 'avatarImageData'},
    'systems': {'avatar_asset_id': 'systemAvatarData'},
  };

  /// PluralKit banners are referenced from Prism's extension, not the record.
  static Map? _holder(Json record, String field) {
    if (field != _pkBanner) return record;
    final prism = extensionObject(record['extensions'])?['prism'];
    return prism is Map ? prism : null;
  }

  static void setReference(Json record, String field, String? assetId) {
    if (field == _pkBanner && assetId != null) {
      final extensions =
          extensionObject(record['extensions']) ?? <String, dynamic>{};
      record['extensions'] = extensions;
      extensions.putIfAbsent('prism', () => <String, dynamic>{});
    }
    final holder = _holder(record, field);
    if (holder == null) return;
    if (field == _pkBanner && assetId == null) {
      holder.remove(field);
    } else {
      holder[field] = assetId;
    }
  }

  /// Compact [archive] in place, right after its import was written.
  ///
  /// [current] is native state after the import, [existingIds] the
  /// `collection/id` keys that were there before it (an import never rewrites
  /// those), and [superseded] the earlier archives of the same origin.
  static void compact(
    Json archive, {
    required Json current,
    required Set<String> existingIds,
    required bool wroteSystemProfile,
    required List<Json> superseded,
  }) {
    final live = _liveRows(current);
    final imported = _previouslyImported(superseded, live);
    final envelope = archive['envelope'] as Json;
    final files = archive['files'] as Json;
    final assets = {
      for (final asset in PluralPortMapper.rows(envelope, 'assets'))
        asset['id'] as String: asset,
    };

    final taken = <String, List<_Slot>>{};
    for (final slot in _slots(archive)) {
      final asset = assets[slot.assetId];
      final encoded = files[asset?['bundle_path']];
      final hash = asset?['sha256'];
      if (encoded is! String || hash is! String) continue;
      final value = live[slot.rowKey]?[slot.nativeField];
      final written = slot.rowKey == systemKey
          ? wroteSystemProfile
          : !existingIds.contains(slot.rowKey);
      if ((written && value != null) ||
          value == encoded ||
          imported[slot.key] == hash) {
        imported[slot.key] = hash;
        taken.putIfAbsent(slot.assetId, () => []).add(slot);
      }
    }

    // Detach the references first: whatever still mentions an asset after that
    // is a use Prism didn't take over.
    for (final slot in taken.values.expand((slots) => slots)) {
      setReference(slot.record, slot.field, null);
    }
    final mentions = _Mentions(envelope);
    final dropped = <String>{};
    for (final entry in taken.entries) {
      if (mentions.usedElsewhere(assets[entry.key]!)) {
        for (final slot in entry.value) {
          setReference(slot.record, slot.field, slot.assetId);
        }
        continue;
      }
      dropped.add(entry.key);
    }
    final kept = [
      for (final asset in assets.values)
        if (!dropped.contains(asset['id'])) asset,
    ];
    PluralPortMapper.setRows(envelope, 'assets', kept);
    final keptPaths = kept.map((asset) => asset['bundle_path']).toSet();
    for (final id in dropped) {
      final path = assets[id]!['bundle_path'];
      if (!keptPaths.contains(path)) files.remove(path);
    }

    // The recorded row would carry Prism's copy of the image as well. Without
    // it, versions that don't know `droppedImages` see the image as edited and
    // export the live one too.
    final droppedKeys = <String>[];
    for (final slot in dropped.expand((id) => taken[id]!)) {
      droppedKeys.add(slot.key);
      final row = slot.rowKey == systemKey
          ? archive['systemBaseline']
          : (archive['baseline'] as Map)[slot.rowKey];
      if (row is! Map) continue;
      final stripped = {...row.cast<String, dynamic>()}
        ..remove(slot.nativeField);
      if (slot.rowKey == systemKey) {
        archive['systemBaseline'] = stripped;
      } else {
        (archive['baseline'] as Map)[slot.rowKey] = stripped;
      }
    }
    archive['droppedImages'] = droppedKeys;
    archive['importedImages'] = imported;
  }

  /// [row] without its images, for keeping as comparison data only.
  static Json withoutImages(Json row) => {
    for (final entry in row.entries)
      if (!fields.values.any((f) => f.containsValue(entry.key)))
        entry.key: entry.value,
  };

  static Map<String, Json> _liveRows(Json native) => {
    for (final path in ['members', 'groups'])
      for (final row in PluralPortMapper.rows(
        native,
        PluralPortMapper.collections[path]!,
      ))
        '${PluralPortMapper.collections[path]}/${row['id']}': row,
    systemKey: ?PluralPortMapper.rows(native, systemKey).firstOrNull,
  };

  /// Every image reference in [archive] that belongs to a record Prism holds.
  static List<_Slot> _slots(Json archive) {
    final envelope = archive['envelope'] as Json;
    final bindings = archive['bindings'] as Map;
    final slots = <_Slot>[];
    void add(String path, Json record, String rowKey) {
      for (final field in fields[path]!.entries) {
        final assetId = _holder(record, field.key)?[field.key];
        if (assetId is! String) continue;
        slots.add(_Slot(record, field.key, assetId, rowKey, field.value));
      }
    }

    for (final path in ['members', 'groups']) {
      for (final record in PluralPortMapper.rows(envelope, path)) {
        final linked = bindings['$path/${record['id']}'];
        if (linked is! List || linked.length != 1) continue;
        add(
          path,
          record,
          '${PluralPortMapper.collections[path]}/${linked.single}',
        );
      }
    }
    final system = PluralPortMapper.rows(envelope, 'systems').firstOrNull;
    if (system != null && archive['systemProfileImported'] == true) {
      add('systems', system, systemKey);
    }
    return slots;
  }

  /// Source hashes of images earlier imports of this origin already took.
  static Map<String, dynamic> _previouslyImported(
    List<Json> superseded,
    Map<String, Json> live,
  ) {
    final ordered = [...superseded]
      ..sort(
        (a, b) => (a['imported_at'] as String? ?? '').compareTo(
          b['imported_at'] as String? ?? '',
        ),
      );
    final result = <String, dynamic>{};
    final seen = <String>{};
    for (final archive in ordered) {
      final recorded = archive['importedImages'];
      if (recorded is Map) {
        result.addAll(recorded.cast<String, dynamic>());
        continue;
      }
      // Archives from before this was recorded: only the first import of a row
      // wrote its image, and only an image unchanged since proves which.
      final assets = {
        for (final asset in PluralPortMapper.rows(
          archive['envelope'] as Json,
          'assets',
        ))
          asset['id']: asset,
      };
      final rows = <String>{};
      for (final slot in _slots(archive)) {
        rows.add(slot.rowKey);
        if (seen.contains(slot.rowKey)) continue;
        final before = slot.rowKey == systemKey
            ? archive['systemBaseline']
            : (archive['baseline'] as Map)[slot.rowKey];
        final value = before is Map ? before[slot.nativeField] : null;
        final hash = assets[slot.assetId]?['sha256'];
        if (value != null &&
            hash is String &&
            live[slot.rowKey]?[slot.nativeField] == value) {
          result[slot.key] = hash;
        }
      }
      seen.addAll(rows);
      seen.addAll((archive['baseline'] as Map).keys.cast<String>());
    }
    return result;
  }
}

class _Slot {
  _Slot(this.record, this.field, this.assetId, this.rowKey, this.nativeField);

  final Json record;
  final String field;
  final String assetId;
  final String rowKey;
  final String nativeField;

  String get key => '$rowKey/$nativeField';
}

/// Index of the text in a file, for finding uses of an asset by ID, path or
/// hash anywhere, including inside other apps' opaque data. Errs towards "used".
class _Mentions {
  _Mentions(Json envelope) {
    for (final entry in envelope.entries) {
      if (entry.key != 'assets') _collect(entry.value, _words, _whole);
    }
    for (final asset in PluralPortMapper.rows(envelope, 'assets')) {
      final words = <String>{};
      _collect(
        {...asset}
          ..remove('id')
          ..remove('source_refs')
          ..remove('bundle_path')
          ..remove('sha256'),
        words,
        words,
      );
      _ownWords[asset['id'] as String] = words;
      for (final word in words) {
        _assetWords[word] = (_assetWords[word] ?? 0) + 1;
      }
    }
  }

  // Longer strings are searched directly; splitting embedded files is wasteful.
  static const _maxSplit = 64 * 1024;
  static final _separators = RegExp(r'[^\w.\-]+');

  final _words = <String>{};
  final _whole = <String>{};
  final _long = <String>[];
  final _assetWords = <String, int>{};
  final _ownWords = <String, Set<String>>{};

  void _collect(dynamic value, Set<String> words, Set<String> whole) {
    if (value is Map) {
      for (final entry in value.entries) {
        _collect(entry.key, words, whole);
        _collect(entry.value, words, whole);
      }
    } else if (value is List) {
      for (final item in value) {
        _collect(item, words, whole);
      }
    } else if (value is String) {
      if (value.length > _maxSplit) {
        _long.add(value);
        return;
      }
      whole.add(value);
      words.addAll(value.split(_separators));
      if (value.contains('%')) {
        try {
          words.addAll(Uri.decodeFull(value).split(_separators));
        } on ArgumentError {
          // Not percent-encoded.
        }
      }
    }
  }

  bool usedElsewhere(Json asset) {
    final prism = extensionObject(asset['extensions'])?['prism'];
    final attachments = prism is Map ? prism['media_attachments'] : null;
    if (attachments is List && attachments.isNotEmpty) return true;

    final id = asset['id'] as String;
    final own = _ownWords[id]!;
    bool otherAsset(String word) =>
        (_assetWords[word] ?? 0) > (own.contains(word) ? 1 : 0);

    final path = asset['bundle_path'] as String;
    final fileName = path.split('/').last.split(_separators).last;
    for (final word in [id, fileName, asset['sha256'] as String]) {
      if (_words.contains(word) ||
          otherAsset(word) ||
          _long.any((text) => text.contains(word))) {
        return true;
      }
    }
    // Opaque data still uses the producer's own IDs, which can be as short as
    // "1", so those only count as a whole value.
    for (final ref in asset['source_refs'] as List? ?? const []) {
      final original = ref is Map ? ref['id'] : null;
      if (original is String &&
          (_whole.contains(original) || otherAsset(original))) {
        return true;
      }
    }
    return false;
  }
}
