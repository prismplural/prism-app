/// Prism keeps its own copy of the avatars and banners it imports, so the
/// archive of the source file must not keep the originals too. Anything Prism
/// didn't take over has to stay.
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_plurality/core/database/app_database.dart';
import 'package:prism_plurality/core/sync/sync_runtime_state.dart';
import 'package:prism_plurality/features/pluralport/services/pluralport_bundle.dart';
import 'package:prism_plurality/features/pluralport/services/pluralport_mapper.dart';
import 'package:prism_plurality/features/pluralport/services/pluralport_preservation.dart';
import 'package:prism_plurality/features/pluralport/services/pluralport_service.dart';

import 'complex_fixture.dart' show fixturePng;
import 'harness.dart';

const _names = [
  'avatar',
  'banner',
  'pk',
  'group',
  'system',
  'gallery',
  'shared',
];

Map<String, Object> _files() => {
  for (final (i, name) in _names.indexed)
    'media/$name.png': fixturePng(20 + i * 30),
};

Json _document() => {
  'pluralport_version': '0.1',
  'producer': {'app': 'Other', 'app_id': 'other', 'exporter_version': '1'},
  'systems': [
    {'id': 'system', 'name': 'System', 'avatar_asset_id': 'system-image'},
  ],
  'members': [
    {
      'id': 'member',
      'system_id': 'system',
      'name': 'Member',
      'created_at': '2026-01-02T03:04:05.123456+00:00',
      'avatar_asset_id': 'avatar-image',
      'banner_asset_id': 'banner-image',
      'extensions': {
        'other': {'palette': 'amber'},
        'prism': {'pk_banner_asset_id': 'pk-image'},
      },
    },
    {
      'id': 'second',
      'system_id': 'system',
      'name': 'Second',
      'created_at': '2026-01-02T03:04:05Z',
      'avatar_asset_id': 'shared-image',
    },
  ],
  'groups': [
    {
      'id': 'group',
      'system_id': 'system',
      'name': 'Group',
      'avatar_asset_id': 'group-image',
    },
  ],
  'assets': [
    for (final name in _names)
      {
        'id': '$name-image',
        'kind': 'image',
        'mime_type': 'image/png',
        'bundle_path': 'media/$name.png',
      },
  ],
  'extensions': {
    'other': {
      'gallery': [
        {'asset': 'gallery-image'},
        {'text': 'See ![pic](file://media/shared.png)'},
      ],
    },
  },
};

void main() {
  late Directory directory;
  late AppDatabase db;
  late PluralPortService service;

  PluralPortService serviceFor(AppDatabase database) => PluralPortService(
    db: database,
    exporter: makeExport(database),
    importer: makeImport(database, supportDirectory: directory),
    supportDirectory: () async => directory,
  );

  PluralPortImportPlan plan({Json? document, Map<String, Object>? files}) =>
      PluralPortMapper.plan(
        PluralPortBundle(
          PluralPortMapper.clone(document ?? _document()),
          files: (files ?? _files()).cast(),
        ),
      );

  Future<Json> archive() async => (await PluralPortPreservation(
    db,
  ).documents()).where((a) => a['kind'] == 'import').single;

  Set<String> keptFiles(Json archive) =>
      (archive['files'] as Map).keys.cast<String>().toSet();

  Future<Json> native() async => (await makeExport(db).buildExport()).toJson();

  Json record(Json envelope, String path, String name) => PluralPortMapper.rows(
    envelope,
    path,
  ).singleWhere((row) => row['name'] == name);

  String? exportedImage(PluralPortBundle bundle, dynamic assetId) {
    if (assetId == null) return null;
    final asset = PluralPortMapper.rows(
      bundle.envelope,
      'assets',
    ).singleWhere((a) => a['id'] == assetId);
    return base64Encode(bundle.assetBytes(asset)!);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('pluralport-images-');
    db = makeDb();
    service = serviceFor(db);
  });
  tearDown(() async {
    syncCredentialsPersisted.value = false;
    await db.close();
    await directory.delete(recursive: true);
  });

  test('imported avatars and banners are not kept a second time', () async {
    await service.importPlan(plan(), importSystemProfile: true);

    final kept = await archive();
    expect(keptFiles(kept), {'media/gallery.png', 'media/shared.png'});
    expect(
      PluralPortMapper.rows(
        kept['envelope'] as Json,
        'assets',
      ).map((a) => a['bundle_path']).toSet(),
      {'media/gallery.png', 'media/shared.png'},
    );
    // Nor hidden in the comparison rows.
    final row = PluralPortMapper.rows(
      await native(),
      'headmates',
    ).singleWhere((r) => r['name'] == 'Member');
    for (final field in [
      'profilePhotoData',
      'profileHeaderImageData',
      'pkBannerImageData',
    ]) {
      expect(row[field], isNotNull, reason: field);
      expect(jsonEncode(kept), isNot(contains(row[field])), reason: field);
    }
  });

  test('exports carry the images Prism kept', () async {
    await service.importPlan(plan(), importSystemProfile: true);
    final live = await native();
    final bundle = await service.exportBundle();
    final envelope = bundle.envelope;

    final member = record(envelope, 'members', 'Member');
    final row = PluralPortMapper.rows(
      live,
      'headmates',
    ).singleWhere((r) => r['name'] == 'Member');
    expect(
      exportedImage(bundle, member['avatar_asset_id']),
      row['profilePhotoData'],
    );
    expect(
      exportedImage(bundle, member['banner_asset_id']),
      row['profileHeaderImageData'],
    );
    expect(
      exportedImage(
        bundle,
        ((member['extensions'] as Map)['prism'] as Map)['pk_banner_asset_id'],
      ),
      row['pkBannerImageData'],
    );
    expect(
      exportedImage(
        bundle,
        record(envelope, 'groups', 'Group')['avatar_asset_id'],
      ),
      PluralPortMapper.rows(live, 'memberGroups').single['avatarImageData'],
    );
    expect(
      exportedImage(
        bundle,
        PluralPortMapper.rows(envelope, 'systems').first['avatar_asset_id'],
      ),
      PluralPortMapper.rows(live, 'systemSettings').single['systemAvatarData'],
    );
    // The record itself still counts as unedited and keeps its source shape.
    expect(member['created_at'], '2026-01-02T03:04:05.123456+00:00');
    expect((member['extensions'] as Map)['other'], {'palette': 'amber'});
    expect(((member['extensions'] as Map)['prism'] as Map)['native'], isNull);
    expect(bundle.files.keys, contains('media/gallery.png'));
    expect(PluralPortService.validateBundle(bundle), isEmpty);

    // And another install gets the same avatar back.
    final other = makeDb();
    addTearDown(other.close);
    await serviceFor(other).importPlan(
      PluralPortMapper.plan(PluralPortBundle.decode(bundle.encode())),
    );
    final restored = PluralPortMapper.rows(
      (await makeExport(other).buildExport()).toJson(),
      'headmates',
    ).singleWhere((r) => r['name'] == 'Member');
    expect(restored['profilePhotoData'], row['profilePhotoData']);
  });

  test('a system avatar stays when the profile was not imported', () async {
    await service.importPlan(plan());
    expect(keptFiles(await archive()), contains('media/system.png'));
  });

  test('exports follow an avatar changed or removed after import', () async {
    await service.importPlan(plan());
    Future<void> setAvatar(Value<dynamic> value) =>
        (db.update(db.members)..where((t) => t.name.equals('Member'))).write(
          MembersCompanion(avatarImageData: Value(value.value)),
        );

    final changed = fixturePng(250);
    await setAvatar(Value(changed));
    var bundle = await service.exportBundle();
    expect(
      exportedImage(
        bundle,
        record(bundle.envelope, 'members', 'Member')['avatar_asset_id'],
      ),
      base64Encode(changed),
    );

    await setAvatar(const Value(null));
    bundle = await service.exportBundle();
    expect(
      record(bundle.envelope, 'members', 'Member')['avatar_asset_id'],
      isNull,
    );
    // Importing the same file again doesn't bring the original back in either.
    await service.importPlan(plan());
    expect(keptFiles(await archive()), isNot(contains('media/avatar.png')));
  });

  test(
    'importing again replaces the old copy, on synced devices too',
    () async {
      await service.importPlan(plan(), importSystemProfile: true);
      final first = await db.select(db.pluralPortUnsupported).get();
      final before = await service.exportBundle();

      syncCredentialsPersisted.value = true;
      await service.importPlan(plan());
      final rows = await db.select(db.pluralPortUnsupported).get();
      final old = rows.where((r) => first.any((f) => f.id == r.id));
      expect(old, hasLength(first.length));
      expect(old.every((r) => r.isDeleted && r.payload.isEmpty), isTrue);

      final deletes = (await db.select(db.syncOpOutbox).get())
          .where((op) => op.entityTable == 'plural_port_unsupported')
          .where((op) => op.opType == 'delete')
          .map((op) => op.entityId);
      expect(deletes.toSet(), first.map((r) => r.id).toSet());

      expect(keptFiles(await archive()), {
        'media/gallery.png',
        'media/shared.png',
      });
      final after = await service.exportBundle();
      for (final path in ['members', 'groups', 'systems']) {
        expect(
          PluralPortMapper.rows(after.envelope, path).map(canonicalJson),
          PluralPortMapper.rows(before.envelope, path).map(canonicalJson),
          reason: path,
        );
      }
      expect(after.files.keys.toSet(), before.files.keys.toSet());
    },
  );

  test('importing again slims a copy kept by an older version', () async {
    await service.importPlan(plan(), importSystemProfile: true);
    // What 0.17.0 stored: every file, and whole rows to compare against.
    final live = await native();
    final legacy = PluralPortMapper.clone(plan().archive);
    final bound = (legacy['bindings'] as Map).values
        .expand((ids) => ids as List)
        .toSet();
    legacy['baseline'] = {
      for (final collection in PluralPortMapper.collections.values)
        for (final row in PluralPortMapper.rows(live, collection))
          if (bound.contains(row['id'])) '$collection/${row['id']}': row,
    };
    legacy['systemProfileImported'] = true;
    legacy['systemBaseline'] = PluralPortMapper.rows(
      live,
      'systemSettings',
    ).single;
    legacy['imported_at'] = '2026-11-01T00:00:00.000Z';
    await db.delete(db.pluralPortUnsupported).go();
    await PluralPortPreservation(db).retain(legacy);
    expect(keptFiles(await archive()), hasLength(_names.length));

    await service.importPlan(plan());
    expect(keptFiles(await archive()), {
      'media/gallery.png',
      'media/shared.png',
    });
    final bundle = await service.exportBundle();
    expect(
      exportedImage(
        bundle,
        record(bundle.envelope, 'members', 'Member')['avatar_asset_id'],
      ),
      PluralPortMapper.rows(
        live,
        'headmates',
      ).singleWhere((r) => r['name'] == 'Member')['profilePhotoData'],
    );
  });

  test('a newer avatar Prism did not adopt is kept', () async {
    await service.importPlan(plan());
    final original = (await native())['headmates'];
    await service.importPlan(
      plan(files: {..._files(), 'media/avatar.png': fixturePng(255)}),
    );
    // A repeat import leaves existing members alone.
    expect((await native())['headmates'], original);
    final kept = keptFiles(await archive());
    expect(kept, contains('media/avatar.png'));
    expect(kept, isNot(contains('media/banner.png')));
  });

  test(
    'restoring an older backup does not bring a replaced copy back',
    () async {
      await service.importPlan(plan());
      final backup = jsonEncode(await native());
      await service.importPlan(plan());
      final kept = await archive();

      await makeImport(db, supportDirectory: directory).importData(backup);
      expect(await archive(), kept);

      // A fresh install has nothing newer, so there the backup's copy is used.
      final other = makeDb();
      addTearDown(other.close);
      await makeImport(other, supportDirectory: directory).importData(backup);
      expect(
        (await PluralPortPreservation(
          other,
        ).documents()).where((a) => a['kind'] == 'import'),
        hasLength(1),
      );
      final bundle = await serviceFor(other).exportBundle();
      expect(
        exportedImage(
          bundle,
          record(bundle.envelope, 'members', 'Member')['avatar_asset_id'],
        ),
        isNotNull,
      );
    },
  );

  test('copies from other files are left alone', () async {
    await service.importPlan(plan());
    final other = _document()
      ..['producer'] = {'app': 'Third', 'app_id': 'third'};
    await service.importPlan(plan(document: other));
    expect(
      (await PluralPortPreservation(
        db,
      ).documents()).where((a) => a['kind'] == 'import'),
      hasLength(2),
    );
  });
}
