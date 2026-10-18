import 'package:flutter_test/flutter_test.dart';
import 'package:shadowplay_toggler/models/rule_intent.dart';
import 'package:shadowplay_toggler/services/batch_service.dart';
import 'package:shadowplay_toggler/services/remove_exclusion_service.dart';
import '_fakes.dart';
import 'memory_driver.dart';

void main() {
  test(
    'clearing a missing attachment does not change a same-named profile intent',
    () async {
      final missing = fakeManagedRule(exePath: 'missing.exe');
      final other = fakeManagedRule(exePath: 'other.exe', intendedValue: 42);
      final repo = MemoryRules([missing, other]);
      final driver = MemoryDriver([
        DriverProfile('missing.exe', ['other.exe'], 42),
      ]);
      final result = await BatchService(
        driver,
        RemoveExclusionService(driver, repo),
        repo,
      ).batchDisable([missing]);
      expect(result.succeeded, 1);
      expect((await repo.getRuleByExePath('other.exe'))!.intendedValue, 42);
      expect(
        (await repo.getRuleByExePath('other.exe'))!.intentKind,
        RuleIntent.explicit,
      );
    },
  );
  test('ambiguity the driver cannot resolve refuses mutation', () async {
    final rule = fakeManagedRule(exePath: 'a.exe');
    final repo = MemoryRules([rule]);
    final driver = _UnresolvableDriver([
      DriverProfile('A', ['a.exe'], 0),
      DriverProfile('B', ['a.exe'], 0),
    ]);
    final result = await BatchService(
      driver,
      RemoveExclusionService(driver, repo),
      repo,
    ).batchEnable([rule]);
    expect(result.failed, 1);
    expect(driver.writes, 0);
  });

  test(
    'batch enable persists recreated profile identity and per-entry failure',
    () async {
      final ok = fakeManagedRule(
        id: 1,
        exePath: 'ok.exe',
        profileName: 'Old name',
      );
      final bad = fakeManagedRule(id: 2, exePath: 'bad.exe');
      final repo = MemoryRules([ok, bad]);
      final driver = MemoryDriver()..failPaths.add(bad.exePath);
      final result = await BatchService(
        driver,
        RemoveExclusionService(driver, repo),
        repo,
      ).batchEnable([ok, bad]);
      expect(result.succeeded, 1);
      expect(result.errorsByExePath.keys, [bad.exePath]);
      expect(
        (await repo.getRuleByExePath(ok.exePath))!.profileName,
        'Recreated profile',
      );
    },
  );
  test(
    'batch clear preserves missing managed entry and records default intent',
    () async {
      final rule = fakeManagedRule(id: 1);
      final repo = MemoryRules([rule]);
      final driver = MemoryDriver();
      final result = await BatchService(
        driver,
        RemoveExclusionService(driver, repo),
        repo,
      ).batchDisable([rule]);
      expect(result.succeeded, 1);
      expect(repo.rows.single.intentKind, RuleIntent.restoreDefault);
      expect(repo.rows.single.intendedValue, 0);
    },
  );
  test(
    'shared-profile batch performs one write and updates both intentions',
    () async {
      final a = fakeManagedRule(id: 1, exePath: 'a.exe');
      final b = fakeManagedRule(id: 2, exePath: 'b.exe');
      final repo = MemoryRules([a, b]);
      final driver = MemoryDriver([
        DriverProfile('Shared', ['a.exe', 'b.exe'], 0),
      ]);
      final result = await BatchService(
        driver,
        RemoveExclusionService(driver, repo),
        repo,
      ).batchEnable([a, b]);
      expect(result.succeeded, 2);
      expect(driver.writes, 1);
      expect(
        repo.rows.every(
          (r) => r.profileName == 'Shared' && r.intendedValue == 0x10000000,
        ),
        isTrue,
      );
    },
  );
  test(
    'batch skips verified already-correct values and accepts empty input',
    () async {
      final rule = fakeManagedRule(exePath: 'a.exe');
      final repo = MemoryRules([rule]);
      final driver = MemoryDriver([
        DriverProfile('A', ['a.exe'], 0x10000000),
      ]);
      final batch = BatchService(
        driver,
        RemoveExclusionService(driver, repo),
        repo,
      );
      expect((await batch.batchEnable([rule])).succeeded, 1);
      expect(driver.writes, 0);
      expect((await batch.batchEnable([])).total, 0);
    },
  );
  test('repair preserves custom DWORD and missing default intent', () async {
    final custom = fakeManagedRule(exePath: 'custom.exe', intendedValue: 42);
    final cleared = fakeManagedRule(
      exePath: 'clear.exe',
      intendedValue: 0,
    ).copyWith(intentKind: RuleIntent.restoreDefault);
    final repo = MemoryRules([custom, cleared]);
    final driver = MemoryDriver([
      DriverProfile('Custom', ['custom.exe'], 1),
    ]);
    final batch = BatchService(
      driver,
      RemoveExclusionService(driver, repo),
      repo,
    );
    expect((await batch.repair([custom, cleared])).succeeded, 2);
    expect(driver.find('custom.exe')!.value, 42);
    expect(driver.find('clear.exe'), isNull);
    expect(
      (await repo.getRuleByExePath('clear.exe'))!.intentKind,
      RuleIntent.restoreDefault,
    );
  });
  test(
    'repair rejects contradictory shared intent without a driver write',
    () async {
      final a = fakeManagedRule(exePath: 'a.exe', intendedValue: 42);
      final b = fakeManagedRule(
        exePath: 'b.exe',
        intendedValue: 0,
      ).copyWith(intentKind: RuleIntent.restoreDefault);
      final repo = MemoryRules([a, b]);
      final driver = MemoryDriver([
        DriverProfile('Shared', ['a.exe', 'b.exe'], 1),
      ]);
      final result = await BatchService(
        driver,
        RemoveExclusionService(driver, repo),
        repo,
      ).repair([a, b]);
      expect(result.failed, 2);
      expect(driver.writes, 0);
    },
  );
}

/// The driver's own lookup fails, so the two inventory candidates stay
/// ambiguous.
class _UnresolvableDriver extends MemoryDriver {
  _UnresolvableDriver(super.initial);
  @override
  Future<Map<String, dynamic>?> findApplication(String path) async => {
    'found': false,
  };
}
