import 'package:flutter_test/flutter_test.dart';
import 'package:shadowplay_toggler/models/managed_rule.dart';
import 'package:shadowplay_toggler/models/rule_intent.dart';
import 'package:shadowplay_toggler/services/scan_service.dart';

import '_fakes.dart';
import 'memory_driver.dart';

/// Answers `findApplication` the way NVIDIA's own lookup would, including
/// wildcard attachments the in-memory driver's matcher doesn't model.
class _ResolvingDriver extends MemoryDriver {
  final Map<String, Map<String, dynamic>> answers;
  _ResolvingDriver(super.initial, this.answers);
  @override
  Future<Map<String, dynamic>?> findApplication(String path) async =>
      answers[path] ?? {'found': false};
}

ManagedRule _rule(String path, String profile) =>
    fakeManagedRule(id: 1, exePath: path, profileName: profile);

void main() {
  const brave =
      r'C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe';

  test('same bare name in two profiles resolves through the driver', () async {
    final driver = _ResolvingDriver(
      [
        DriverProfile('Brave', ['brave.exe'], null),
        DriverProfile('Brave Browser', ['brave.exe'], 0x10000000),
      ],
      {
        brave: {
          'found': true,
          'appName': 'brave.exe',
          'profileName': 'Brave Browser',
        },
      },
    );
    final rule = _rule(brave, 'Brave Browser');
    final scan = await ScanService(driver, MemoryRules([rule])).scanProfiles();
    expect(scan.unknownManagedPaths, isEmpty);
    expect(scan.managedObservations[brave]!.profileName, 'Brave Browser');
    expect(scan.managedExeLiveValues[brave], 0x10000000);
    expect(scan.driftedManagedRules, isEmpty);
  });

  test('unresolved cross-profile ambiguity stays unknown', () async {
    final driver = _ResolvingDriver([
      DriverProfile('Brave', ['brave.exe'], null),
      DriverProfile('Brave Browser', ['brave.exe'], null),
    ], const {});
    final scan = await ScanService(
      driver,
      MemoryRules([_rule(brave, 'Brave Browser')]),
    ).scanProfiles();
    expect(scan.unknownManagedPaths, {brave});
    expect(scan.managedObservations[brave], isNull);
  });

  test('duplicate attachments inside one profile are not ambiguous', () async {
    final driver = _ResolvingDriver([
      DriverProfile('Brave Browser', ['brave.exe', 'BRAVE.EXE'], 0x10000000),
    ], const {});
    final scan = await ScanService(
      driver,
      MemoryRules([_rule(brave, 'Brave Browser')]),
    ).scanProfiles();
    expect(scan.unknownManagedPaths, isEmpty);
    expect(scan.managedExeLiveValues[brave], 0x10000000);
  });

  test('wildcard attachment is observed instead of reported missing', () async {
    final driver = _ResolvingDriver(
      [
        DriverProfile('Magix VEGAS Pro', ['vegas*.exe'], null),
      ],
      {
        'vegas220.exe': {
          'found': true,
          'appName': 'vegas*.exe',
          'profileName': 'Magix VEGAS Pro',
        },
      },
    );
    final rule = _rule(
      'vegas220.exe',
      'Magix VEGAS Pro',
    ).copyWith(intentKind: RuleIntent.explicit);
    final scan = await ScanService(driver, MemoryRules([rule])).scanProfiles();
    expect(scan.orphanedManagedRules, isEmpty);
    expect(
      scan.managedObservations['vegas220.exe']!.profileName,
      'Magix VEGAS Pro',
    );
    // The exclusion was wiped (setting absent), which is drift, not loss.
    expect(scan.driftedManagedRules.single.exePath, 'vegas220.exe');
  });
}
