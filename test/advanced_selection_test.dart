import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shadowplay_toggler/models/exclusion_rule.dart';
import 'package:shadowplay_toggler/models/scan_result.dart';
import 'package:shadowplay_toggler/providers/scan_provider.dart';
import 'package:shadowplay_toggler/providers/apply_exclusion_provider.dart';
import 'package:shadowplay_toggler/providers/database_provider.dart';
import 'package:shadowplay_toggler/providers/nvapi_service_provider.dart';
import 'package:shadowplay_toggler/providers/profile_exclusion_state_provider.dart';
import 'package:shadowplay_toggler/providers/selected_rule_provider.dart';
import 'package:shadowplay_toggler/widgets/advanced_editor.dart';
import 'services/_fakes.dart';
import 'services/memory_driver.dart';

ScanResult observation(String path, int value) => ScanResult(
  observations: [
    ScannedRule(
      profileName: path,
      profileIsPredefined: false,
      appExePath: path,
      appIsPredefined: false,
      currentValue: value,
      predefinedValue: 0,
      isCurrentPredefined: false,
      isPredefinedValid: false,
      settingLocation: 'current_profile',
    ),
  ],
);

void main() {
  setUpAll(registerCommonFallbackValues);
  testWidgets('late advanced lookup cannot overwrite a newly selected row', (
    tester,
  ) async {
    final a = ExclusionRule.fromManagedRule(
      fakeManagedRule(exePath: 'a.exe', profileName: 'a.exe'),
    );
    final b = ExclusionRule.fromManagedRule(
      fakeManagedRule(exePath: 'b.exe', profileName: 'b.exe'),
    );
    final selection = ValueNotifier(a);
    addTearDown(selection.dispose);
    final first = Completer<ScanResult>();
    final scan = MockScanService();
    var calls = 0;
    when(() => scan.scanProfiles()).thenAnswer(
      (_) =>
          ++calls == 1 ? first.future : Future.value(observation('b.exe', 42)),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scanServiceProvider.overrideWithValue(scan)],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ValueListenableBuilder(
                valueListenable: selection,
                builder: (context, rule, _) =>
                    AdvancedEditor(rule: rule, allowEdit: true),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Advanced'));
    await tester.pump();
    selection.value = b;
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '0x0000002A',
    );
    first.complete(observation('a.exe', 123));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '0x0000002A',
    );
  });
  test(
    'mutation publishes all shared observations independently of selection',
    () async {
      final a = fakeManagedRule(
        exePath: 'a.exe',
        profileName: 'Shared',
        intendedValue: 0,
      );
      final b = fakeManagedRule(
        exePath: 'b.exe',
        profileName: 'Shared',
        intendedValue: 0,
      );
      final repo = MemoryRules([a, b]);
      final driver = MemoryDriver([
        DriverProfile('Shared', ['a.exe', 'b.exe'], 0),
      ]);
      final state = MockAppStateRepository();
      when(() => state.getValue(any())).thenAnswer((_) async => null);
      when(() => state.setValues(any())).thenAnswer((_) async {});
      final container = ProviderContainer(
        overrides: [
          managedRulesRepositoryProvider.overrideWithValue(repo),
          nvapiServiceProvider.overrideWithValue(driver),
          appStateRepositoryProvider.overrideWithValue(state),
        ],
      );
      addTearDown(container.dispose);
      container.read(selectedRuleProvider.notifier).state =
          ExclusionRule.fromManagedRule(a);
      final future = container
          .read(applyExclusionServiceProvider)
          .apply(a.exePath);
      container.read(selectedRuleProvider.notifier).state =
          ExclusionRule.fromManagedRule(b);
      expect((await future).success, isTrue);
      expect(container.read(selectedRuleProvider)?.exePath, 'b.exe');
      expect(container.read(profileExclusionStateProvider), {
        'a.exe': true,
        'b.exe': true,
      });
    },
  );
}
