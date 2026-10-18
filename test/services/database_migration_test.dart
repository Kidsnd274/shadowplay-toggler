import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:shadowplay_toggler/models/rule_intent.dart';
import 'package:shadowplay_toggler/services/database_service.dart';
import 'package:shadowplay_toggler/services/managed_rules_repository.dart';

void main() {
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
