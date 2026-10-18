import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shadowplay_toggler/models/exclusion_rule.dart';
import 'package:shadowplay_toggler/models/rule_intent.dart';
import 'package:shadowplay_toggler/services/adopt_rule_service.dart';
import 'package:shadowplay_toggler/services/apply_exclusion_service.dart';
import 'package:shadowplay_toggler/services/managed_rule_actions_service.dart';
import 'package:shadowplay_toggler/services/reconciliation_service.dart';
import 'package:shadowplay_toggler/services/scan_service.dart';
import '_fakes.dart';
import 'memory_driver.dart';

void main() {
  setUpAll(registerCommonFallbackValues);
  test('absent setting does not satisfy an explicit zero override', () async {
    final rule = fakeManagedRule(exePath: 'zero.exe', intendedValue: 0);
    final repo = MemoryRules([rule]);
    final driver = MemoryDriver([
      DriverProfile('Zero', ['zero.exe'], null),
    ]);
    final scan = await ScanService(driver, repo).scanProfiles();
    expect(scan.driftedManagedRules.map((r) => r.exePath), ['zero.exe']);
    expect(scan.orphanedManagedRules, isEmpty);
    final result = await ApplyExclusionService(
      driver,
      repo,
    ).apply(rule.exePath, value: 0);
    expect(result.success, isTrue);
    expect(driver.profiles.single.value, 0);
    expect(driver.writes, 1);
    expect(
      (await ScanService(driver, repo).scanProfiles()).driftedManagedRules,
      isEmpty,
    );
  });
  test(
    'adopt/unadopt never produces a reset; real version changes are informational',
    () async {
      final driver = MemoryDriver([
        DriverProfile('A', ['a.exe'], 0x10000000),
      ]);
      final repo = MemoryRules();
      final state = MockAppStateRepository();
      String? version;
      when(() => state.getValue(any())).thenAnswer((_) async => version);
      when(() => state.setValues(any())).thenAnswer((call) async {
        version =
            (call.positionalArguments.single
                as Map<String, String>)[ReconciliationKeys.driverVersion] ??
            version;
      });
      final reconcile = ReconciliationService(
        ScanService(driver, repo),
        repo,
        state,
      );
      expect((await reconcile.reconcile()).driverVersionChanged, isFalse);
      await repo.insertRule(fakeManagedRule(exePath: 'a.exe'));
      final adopted = await reconcile.reconcile();
      expect(adopted.drsResetDetected, isFalse);
      expect(adopted.rulesNeedingReapply, 0);
      driver.version = '61000 / next';
      final changed = await reconcile.reconcile();
      expect(changed.driverVersionChanged, isTrue);
      expect(changed.rulesNeedingReapply, 0);
      driver.profiles.single.value = 0;
      final reset = await reconcile.reconcile();
      expect(reset.driverVersionChanged, isFalse);
      expect(reset.rulesNeedingReapply, 1);
      driver.complete = false;
      driver.version = '62000 / next';
      final partial = await reconcile.reconcile();
      expect(partial.driverVersionChanged, isFalse);
      expect(version, '61000 / next');
    },
  );
  test(
    'inventory distinguishes absent setting, missing attachment and read failure',
    () async {
      final cleared = fakeManagedRule(
        exePath: 'cleared.exe',
      ).copyWith(intentKind: RuleIntent.restoreDefault);
      final missing = fakeManagedRule(exePath: 'missing.exe');
      final unknown = fakeManagedRule(exePath: 'unknown.exe');
      final repo = MemoryRules([cleared, missing, unknown]);
      final driver = MemoryDriver([
        DriverProfile('Clear', ['cleared.exe'], null),
        DriverProfile('Unknown', ['unknown.exe'], 42, readSucceeded: false),
      ]);
      final scan = await ScanService(driver, repo).scanProfiles();
      expect(scan.orphanedManagedRules.map((r) => r.exePath), ['missing.exe']);
      expect(scan.unknownManagedPaths, contains('unknown.exe'));
      expect(scan.driftedManagedRules, isEmpty);
      expect(scan.managedExeLiveValues['cleared.exe'], 0);
    },
  );
  test(
    'path matching handles aliases, case, slash, renames and duplicate basenames',
    () async {
      final a = fakeManagedRule(exePath: r'C:\A\same.exe');
      final b = fakeManagedRule(exePath: r'D:\B\same.exe');
      final repo = MemoryRules([a, b]);
      final driver = MemoryDriver([
        DriverProfile('Renamed', ['c:/a/SAME.exe'], 42),
      ]);
      var scan = await ScanService(driver, repo).scanProfiles();
      expect(scan.managedExeLiveValues[a.exePath], 42);
      expect(scan.orphanedManagedRules.single.exePath, b.exePath);
      driver.profiles.single.apps = ['same.exe'];
      scan = await ScanService(driver, repo).scanProfiles();
      expect(scan.managedExeLiveValues.values, [42, 42]);
      expect(scan.orphanedManagedRules, isEmpty);
      driver.complete = false;
      driver.profiles.clear();
      scan = await ScanService(driver, repo).scanProfiles();
      expect(scan.orphanedManagedRules, isEmpty);
      expect(scan.unknownManagedPaths.length, 2);
    },
  );
  test(
    'local DB failure reports driver success and preserves recoverable intent',
    () async {
      final rule = fakeManagedRule(exePath: 'a.exe', intendedValue: 0);
      final repo = MemoryRules([rule])..failSave = true;
      final driver = MemoryDriver([
        DriverProfile('A', ['a.exe'], 0),
      ]);
      final result = await ApplyExclusionService(
        driver,
        repo,
      ).apply(rule.exePath);
      expect(result.success, isFalse);
      expect(result.driverUpdated, isTrue);
      expect(result.errorMessage, contains('saving local intent failed'));
      expect(driver.profiles.single.value, 0x10000000);
      expect(repo.rows.single.intendedValue, 0);
      repo.failSave = false;
      expect(
        (await ApplyExclusionService(driver, repo).apply(rule.exePath)).success,
        isTrue,
      );
      expect(driver.writes, 1);
    },
  );
  test(
    'adoption verifies attachment and already-managed adopt+enable still writes',
    () async {
      final rule = fakeManagedRule(exePath: 'a.exe', intendedValue: 0);
      final detected = ExclusionRule.fromManagedRule(rule);
      final repo = MemoryRules();
      final driver = MemoryDriver();
      final adopt = AdoptRuleService(
        driver,
        repo,
        ApplyExclusionService(driver, repo),
      );
      expect((await adopt.adoptRule(detected)).success, isFalse);
      driver.profiles.add(DriverProfile('Renamed', ['a.exe'], 42));
      expect((await adopt.adoptRule(detected)).success, isTrue);
      expect(repo.rows.single.intendedValue, 42);
      expect(repo.rows.single.profileName, 'Renamed');
      expect((await adopt.adoptAndAddExclusion(detected)).success, isTrue);
      expect(driver.writes, 1);
      expect(repo.rows.single.intendedValue, 0x10000000);
    },
  );
  test('delete profile removes all matching managed entries', () async {
    final a = fakeManagedRule(id: 1, exePath: 'a.exe', profileName: 'Shared');
    final b = fakeManagedRule(id: 2, exePath: 'b.exe', profileName: 'Shared');
    final repo = MemoryRules([a, b]);
    final driver = MemoryDriver([
      DriverProfile('Shared', ['a.exe', 'b.exe'], 42),
    ]);
    final actions = ManagedRuleActionsService(
      driver,
      repo,
      ApplyExclusionService(driver, repo),
    );
    expect((await actions.deleteNvidiaProfile(a)).success, isTrue);
    expect(repo.rows, isEmpty);
    expect(driver.profiles, isEmpty);
  });
}
