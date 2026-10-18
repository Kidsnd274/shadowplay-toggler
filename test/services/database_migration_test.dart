import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:shadowplay_toggler/models/rule_intent.dart';
import 'package:shadowplay_toggler/services/database_service.dart';
import 'package:shadowplay_toggler/services/managed_rules_repository.dart';

void main() {
  for (final existingColumns in [
    ['intent_kind'],
    ['attachment_path'],
    ['intent_kind', 'attachment_path'],
  ]) {
    test('v1 migration preserves existing columns: $existingColumns', () async {
      sqfliteFfiInit();
      final temp = Directory.systemTemp.createTempSync('partial_migration_');
      final path = '${temp.path}/rules.db';
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE managed_rules (id INTEGER PRIMARY KEY, exe_path TEXT NOT NULL UNIQUE, exe_name TEXT NOT NULL, profile_name TEXT NOT NULL, profile_was_predefined INTEGER NOT NULL, profile_was_created INTEGER NOT NULL, intended_value INTEGER NOT NULL, previous_value INTEGER, driver_version TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)',
            );
            await db.execute(
              'CREATE TABLE app_state (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
            );
            if (existingColumns.contains('intent_kind')) {
              await db.execute(
                "ALTER TABLE managed_rules ADD COLUMN intent_kind TEXT NOT NULL DEFAULT 'legacy'",
              );
            }
            if (existingColumns.contains('attachment_path')) {
              await db.execute(
                'ALTER TABLE managed_rules ADD COLUMN attachment_path TEXT',
              );
            }
            await db.insert('managed_rules', {
              'id': 7,
              'exe_path': r'C:\Apps\example.exe',
              'exe_name': 'example.exe',
              'profile_name': 'Example',
              'profile_was_predefined': 0,
              'profile_was_created': 1,
              'intended_value': 42,
              'created_at': '2026-01-01',
              'updated_at': '2026-01-01',
              if (existingColumns.contains('intent_kind'))
                'intent_kind': 'explicit',
              if (existingColumns.contains('attachment_path'))
                'attachment_path': 'example.exe',
            });
            await db.insert('app_state', {'key': 'preserved', 'value': 'yes'});
          },
        ),
      );
      await old.close();
      final service = DatabaseService();
      try {
        await service.initialize(databasePath: path);
        expect(await service.db.getVersion(), 2);
        final row = (await ManagedRulesRepository(
          service,
        ).getAllRules()).single;
        expect(row.id, 7);
        expect(row.intendedValue, 42);
        expect(
          row.intentKind,
          existingColumns.contains('intent_kind')
              ? RuleIntent.explicit
              : RuleIntent.legacy,
        );
        expect(
          row.attachmentPath,
          existingColumns.contains('attachment_path') ? 'example.exe' : isNull,
        );
        expect((await service.db.query('app_state')).single['value'], 'yes');
        await service.close();
        await service.initialize(databasePath: path);
        expect(await service.db.getVersion(), 2);
        expect((await ManagedRulesRepository(service).getAllRules()).length, 1);
      } finally {
        await service.close();
        temp.deleteSync(recursive: true);
      }
    });
  }
  test(
    'v1 migration retains values and marks ambiguity without driver writes',
    () async {
      sqfliteFfiInit();
      final temp = Directory.systemTemp.createTempSync('intent_migration_');
      final path = '${temp.path}/rules.db';
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE managed_rules (id INTEGER PRIMARY KEY, exe_path TEXT NOT NULL UNIQUE, exe_name TEXT NOT NULL, profile_name TEXT NOT NULL, profile_was_predefined INTEGER NOT NULL, profile_was_created INTEGER NOT NULL, intended_value INTEGER NOT NULL, previous_value INTEGER, driver_version TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)',
            );
            await db.execute(
              'CREATE TABLE app_state (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
            );
            for (final value in [0, 42, 0x10000000]) {
              await db.insert('managed_rules', {
                'exe_path': '$value.exe',
                'exe_name': '$value.exe',
                'profile_name': 'P$value',
                'profile_was_predefined': 0,
                'profile_was_created': 0,
                'intended_value': value,
                'created_at': '2026-01-01',
                'updated_at': '2026-01-01',
              });
            }
          },
        ),
      );
      await old.close();
      final service = DatabaseService();
      try {
        await service.initialize(databasePath: path);
        final rows = await ManagedRulesRepository(service).getAllRules();
        expect(rows.map((r) => r.intendedValue).toSet(), {0, 42, 0x10000000});
        expect(rows.every((r) => r.intentKind == RuleIntent.legacy), isTrue);
        final repo = ManagedRulesRepository(service);
        await repo.saveRules([
          rows.first.copyWith(intentKind: RuleIntent.restoreDefault),
        ]);
        expect(
          (await repo.getRuleByExePath(rows.first.exePath))!.intentKind,
          RuleIntent.restoreDefault,
        );
        await service.db.execute(
          "CREATE TRIGGER fail_second BEFORE INSERT ON managed_rules WHEN NEW.exe_path = '${rows[1].exePath}' BEGIN SELECT RAISE(ABORT, 'injected failure'); END",
        );
        await expectLater(
          repo.saveRules([
            rows[0].copyWith(intendedValue: 99),
            rows[1].copyWith(intendedValue: 99),
          ]),
          throwsA(isA<DatabaseException>()),
        );
        expect(
          (await repo.getRuleByExePath(rows[0].exePath))!.intendedValue,
          rows[0].intendedValue,
        );
      } finally {
        await service.close();
        temp.deleteSync(recursive: true);
      }
    },
  );
}
