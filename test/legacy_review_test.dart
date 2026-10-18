import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shadowplay_toggler/models/exclusion_rule.dart';
import 'package:shadowplay_toggler/models/rule_intent.dart';
import 'package:shadowplay_toggler/providers/database_provider.dart';
import 'package:shadowplay_toggler/providers/nvapi_service_provider.dart';
import 'package:shadowplay_toggler/providers/scan_provider.dart';
import 'package:shadowplay_toggler/providers/selected_rule_provider.dart';
import 'package:shadowplay_toggler/services/notification_service.dart';
import 'package:shadowplay_toggler/widgets/profile_scope_confirmation.dart';
import 'package:shadowplay_toggler/widgets/right_pane.dart';

import 'services/_fakes.dart';
import 'services/memory_driver.dart';

List<Override> _overrides(MemoryRules repo, MemoryDriver driver) {
  final state = MockAppStateRepository();
  when(() => state.getValue(any())).thenAnswer((_) async => null);
  when(() => state.setValues(any())).thenAnswer((_) async {});
  when(() => state.setValue(any(), any())).thenAnswer((_) async {});
  return [
    managedRulesRepositoryProvider.overrideWithValue(repo),
    nvapiServiceProvider.overrideWithValue(driver),
    appStateRepositoryProvider.overrideWithValue(state),
  ];
}

void main() {
  setUpAll(registerCommonFallbackValues);
  tearDown(() {
    while (NotificationService.current.value != null) {
      NotificationService.dismiss();
    }
  });

  for (final shared in [false, true]) {
    testWidgets(
      'single-entry scope confirmation ${shared ? 'shows' : 'skips'} the '
      'dialog when the profile is ${shared ? '' : 'not '}shared',
      (tester) async {
        final rule = fakeManagedRule(id: 1, exePath: 'a.exe', exeName: 'a.exe');
        final driver = MemoryDriver([
          DriverProfile('A', ['a.exe', if (shared) 'other.exe'], 0x10000000),
        ]);
        bool? confirmed;
        await tester.pumpWidget(
          ProviderScope(
            overrides: _overrides(MemoryRules([rule]), driver),
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => TextButton(
                    onPressed: () async =>
                        confirmed = await confirmProfileScope(
                          context,
                          ref,
                          paths: ['a.exe'],
                          title: 'Enable exclusion?',
                          message: 'Apply.',
                          onlyIfShared: true,
                        ),
                    child: const Text('go'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        if (!shared) {
          expect(find.byType(AlertDialog), findsNothing);
          expect(confirmed, isTrue);
          return;
        }
        expect(find.textContaining('1 other application'), findsOneWidget);
        expect(find.text('other.exe'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
        await tester.pumpAndSettle();
        expect(confirmed, isTrue);
      },
    );
  }

  for (final (label, liveValue, intent, saved, button) in [
    ('explicit value', 0x10000000, RuleIntent.explicit, 0x10000000, 'Confirm'),
    (
      'absent setting',
      null,
      RuleIntent.restoreDefault,
      0,
      "Keep driver's value",
    ),
  ]) {
    testWidgets('keep current setting confirms legacy intent from $label '
        'without writing to the driver', (tester) async {
      final rule = fakeManagedRule(
        id: 1,
        exePath: 'a.exe',
        exeName: 'a.exe',
      ).copyWith(intentKind: RuleIntent.legacy);
      final repo = MemoryRules([rule]);
      final driver = MemoryDriver([
        DriverProfile('A', ['a.exe'], liveValue),
      ]);
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(repo, driver),
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(home: Scaffold(body: RightPane()));
            },
          ),
        ),
      );
      container.read(lastScanResultProvider.notifier).state = await container
          .read(scanServiceProvider)
          .scanProfiles();
      container.read(selectedRuleProvider.notifier).state =
          ExclusionRule.fromManagedRule(rule);
      await tester.pumpAndSettle();

      // Re-enabling is offered only when the driver lost the saved value.
      expect(
        find.text('Re-enable exclusion'),
        liveValue == null ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();

      final row = (await repo.getRuleByExePath('a.exe'))!;
      expect(row.intentKind, intent);
      expect(row.intendedValue, saved);
      expect(driver.writes, 0);
      expect(find.text(button), findsNothing);
      expect(tester.takeException(), isNull);
      while (NotificationService.current.value != null) {
        NotificationService.dismiss();
      }
      await tester.pump();
    });
  }
}
