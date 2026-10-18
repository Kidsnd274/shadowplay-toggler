import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadowplay_toggler/models/rules_export.dart';
import 'package:shadowplay_toggler/models/rule_intent.dart';
import 'package:shadowplay_toggler/services/apply_exclusion_service.dart';
import 'package:shadowplay_toggler/services/rules_export_service.dart';
import '_fakes.dart';
import 'memory_driver.dart';

void main() {
  late Directory temp;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('rules_export_test_');
  });
  tearDown(() {
    temp.deleteSync(recursive: true);
  });
  test('round trip explicit, default, legacy and bare identities', () async {
    final rows = [
      fakeManagedRule(exePath: 'enabled.exe'),
      fakeManagedRule(
        exePath: 'default.exe',
      ).copyWith(intentKind: RuleIntent.restoreDefault, intendedValue: 0),
      fakeManagedRule(
        exePath: 'custom.exe',
        intendedValue: 42,
      ).copyWith(attachmentPath: 'custom.exe'),
      fakeManagedRule(
        exePath: 'legacy.exe',
        intendedValue: 0,
      ).copyWith(intentKind: RuleIntent.legacy),
    ];
    final driver = MemoryDriver([
      for (final r in rows) DriverProfile(r.exePath, [r.exePath], 1),
    ]);
    final source = MemoryRules(rows);
    final target = MemoryRules();
    final file = '${temp.path}/export.json';
    await RulesExportService(
      source,
      ApplyExclusionService(driver, source),
      driver,
    ).exportToFile(file);
    final result = await RulesExportService(
      target,
      ApplyExclusionService(driver, target),
      driver,
    ).importFromFile(file);
    expect(result.imported, 4);
    expect(result.failed, 0);
    expect(driver.find('enabled.exe')!.value, 0x10000000);
    expect(driver.find('default.exe')!.value, isNull);
    expect(driver.find('custom.exe')!.value, 42);
    expect(driver.find('legacy.exe')!.value, 1);
    expect(
      (await target.getRuleByExePath('default.exe'))!.intentKind,
      RuleIntent.restoreDefault,
    );
    expect(
      (await target.getRuleByExePath('custom.exe'))!.attachmentPath,
      'custom.exe',
    );
  });
  test(
    'existing entries are kept without writes; v1 imported for review',
    () async {
      final row = fakeManagedRule(exePath: 'existing.exe', intendedValue: 42);
      final repo = MemoryRules([row]);
      final driver = MemoryDriver();
      final file = File('${temp.path}/legacy.json')
        ..writeAsStringSync(
          jsonEncode({
            'schemaVersion': 1,
            'format': RulesExportDocument.formatId,
            'rules': [
              {'exePath': 'existing.exe', 'intendedValue': 0x10000000},
              {'exePath': 'new.exe', 'intendedValue': 0},
            ],
          }),
        );
      final service = RulesExportService(
        repo,
        ApplyExclusionService(driver, repo),
        driver,
      );
      expect(await service.preview(file.path), contains('keep existing'));
      final result = await service.importFromFile(file.path);
      expect(result.alreadyManaged, 1);
      expect(result.imported, 1);
      expect(
        (await repo.getRuleByExePath('new.exe'))!.intentKind,
        RuleIntent.legacy,
      );
      expect((await repo.getRuleByExePath('existing.exe'))!.intendedValue, 42);
      expect(driver.writes, 0);
    },
  );
  test(
    'missing full paths skip and unknown bare attachments report failure',
    () async {
      final repo = MemoryRules();
      final driver = MemoryDriver();
      final file = File('${temp.path}/missing.json')
        ..writeAsStringSync(
          jsonEncode({
            'schemaVersion': 2,
            'format': RulesExportDocument.formatId,
            'rules': [
              {'exePath': 'Z:/does-not-exist/a.exe', 'intentKind': 'explicit'},
              {'exePath': 'unknown.exe', 'intentKind': 'explicit'},
            ],
          }),
        );
      final result = await RulesExportService(
        repo,
        ApplyExclusionService(driver, repo),
        driver,
      ).importFromFile(file.path);
      expect(result.skippedMissingFile, 1);
      expect(result.failed, 1);
      expect(driver.writes, 0);
    },
  );
  test('invalid DWORDs and malformed documents are rejected', () async {
    for (final value in ['banana', -1, 0x100000000]) {
      expect(
        () => RulesExportEntry.fromJson({
          'exePath': 'a.exe',
          'intendedValue': value,
        }),
        throwsFormatException,
      );
    }
    final repo = MemoryRules();
    final driver = MemoryDriver();
    final service = RulesExportService(
      repo,
      ApplyExclusionService(driver, repo),
      driver,
    );
    for (final raw in [
      '}{',
      '[]',
      '{"schemaVersion":99,"format":"${RulesExportDocument.formatId}"}',
    ]) {
      final file = File('${temp.path}/bad.json')..writeAsStringSync(raw);
      await expectLater(
        service.importFromFile(file.path),
        throwsFormatException,
      );
    }
  });
}
