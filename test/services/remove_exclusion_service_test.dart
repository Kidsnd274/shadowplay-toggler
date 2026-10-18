import 'package:flutter_test/flutter_test.dart';
import 'package:shadowplay_toggler/models/rule_intent.dart';
import 'package:shadowplay_toggler/services/remove_exclusion_service.dart';
import '_fakes.dart';
import 'memory_driver.dart';

void main() {
  test('missing attachment is retained even without an id', () async {
    final rule = fakeManagedRule();
    final repo = MemoryRules([rule]);
    final result = await RemoveExclusionService(
      MemoryDriver(),
      repo,
    ).restoreDefault(rule);
    expect(result.success, isTrue);
    expect(result.removedFromLocalDb, isFalse);
    expect(repo.rows.single.intentKind, RuleIntent.restoreDefault);
  });
  test(
    'clear restores predefined exclusion without promising inactive state',
    () async {
      final rule = fakeManagedRule(exePath: 'a.exe', intendedValue: 42);
      final repo = MemoryRules([rule]);
      final driver = MemoryDriver([
        DriverProfile('A', ['a.exe'], 42, predefined: 0x10000000),
      ]);
      final result = await RemoveExclusionService(
        driver,
        repo,
      ).restoreDefault(rule);
      expect(result.success, isTrue);
      expect(driver.profiles.single.value, 0x10000000);
      expect(repo.rows.single.intentKind, RuleIntent.restoreDefault);
    },
  );
  test('driver failure leaves saved intent unchanged', () async {
    final rule = fakeManagedRule(exePath: 'a.exe');
    final repo = MemoryRules([rule]);
    final driver = MemoryDriver([
      DriverProfile('A', ['a.exe'], 0x10000000),
    ])..failPaths.add('a.exe');
    final result = await RemoveExclusionService(
      driver,
      repo,
    ).restoreDefault(rule);
    expect(result.success, isFalse);
    expect(result.errorMessage, contains('injected clear failure'));
    expect(repo.rows.single.intentKind, RuleIntent.explicit);
  });
}
