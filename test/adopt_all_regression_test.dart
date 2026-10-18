import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shadowplay_toggler/models/exclusion_rule.dart';
import 'package:shadowplay_toggler/models/managed_rule.dart';
import 'package:shadowplay_toggler/providers/database_provider.dart';
import 'package:shadowplay_toggler/providers/detected_rules_provider.dart';
import 'package:shadowplay_toggler/providers/nvapi_service_provider.dart';
import 'package:shadowplay_toggler/providers/profile_exclusion_state_provider.dart';
import 'package:shadowplay_toggler/services/notification_service.dart';
import 'package:shadowplay_toggler/widgets/adopt_rule_button.dart';

import 'services/_fakes.dart';
import 'services/memory_driver.dart';

class _PartialRules extends MemoryRules {
  @override
  Future<int> insertRule(ManagedRule rule) async {
    if (rule.exePath == 'bad.exe') throw StateError('injected DB failure');
    return super.insertRule(rule);
  }
}

void main() {
  setUpAll(registerCommonFallbackValues);
  tearDown(() {
    while (NotificationService.current.value != null) {
      NotificationService.dismiss();
    }
  });
  testWidgets('Adopt All retains failed rows and publishes successful rows', (
    tester,
  ) async {
    final repo = _PartialRules();
    final driver = MemoryDriver([
      DriverProfile('Good', ['good.exe'], 0x10000000),
      DriverProfile('Bad', ['bad.exe'], 0x10000000),
    ]);
    final state = MockAppStateRepository();
    when(() => state.getValue(any())).thenAnswer((_) async => null);
    when(() => state.setValues(any())).thenAnswer((_) async {});
    when(() => state.setValue(any(), any())).thenAnswer((_) async {});
    final container = ProviderContainer(
      overrides: [
        managedRulesRepositoryProvider.overrideWithValue(repo),
        nvapiServiceProvider.overrideWithValue(driver),
        appStateRepositoryProvider.overrideWithValue(state),
      ],
    );
    addTearDown(container.dispose);
    container.read(detectedRulesProvider.notifier).setRules([
      for (final profile in driver.profiles)
        ExclusionRule.fromManagedRule(
          fakeManagedRule(
            exePath: profile.apps.single,
            profileName: profile.name,
          ),
        ),
    ]);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: AdoptAllButton())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Adopt All (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Adopt All'));
    await tester.pumpAndSettle();
    expect(repo.rows.map((r) => r.exePath), ['good.exe']);
    expect(container.read(detectedRulesProvider).rules.map((r) => r.exePath), [
      'bad.exe',
    ]);
    expect(container.read(profileExclusionStateProvider)['good.exe'], isTrue);
    expect(driver.writes, 0);
    expect(NotificationService.current.value?.message, contains('1 failed'));
  });
}
