import 'package:mocktail/mocktail.dart';
import 'package:shadowplay_toggler/providers/database_provider.dart';
import 'package:shadowplay_toggler/providers/nvapi_service_provider.dart';
import 'services/memory_driver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadowplay_toggler/models/managed_rule.dart';
import 'package:shadowplay_toggler/models/exclusion_rule.dart';
import 'package:shadowplay_toggler/providers/managed_rules_provider.dart';
import 'package:shadowplay_toggler/providers/detected_rules_provider.dart';
import 'package:shadowplay_toggler/providers/nvidia_defaults_provider.dart';
import 'package:shadowplay_toggler/providers/multi_select_provider.dart';
import 'package:shadowplay_toggler/providers/search_provider.dart';
import 'package:shadowplay_toggler/providers/selected_rule_provider.dart';
import 'package:shadowplay_toggler/services/notification_service.dart';
import 'package:shadowplay_toggler/widgets/left_pane.dart';
import 'package:shadowplay_toggler/widgets/batch_action_bar.dart';
import 'package:shadowplay_toggler/widgets/rule_list_tile.dart';
import 'services/_fakes.dart';

class Rules extends ManagedRulesNotifier {
  final List<ManagedRule> rules;
  Rules(this.rules);
  @override
  Future<List<ManagedRule>> build() async => rules;
}

final _enableAll = find.byIcon(Icons.done_all);
final _select = find.byIcon(Icons.checklist);

void main() {
  setUpAll(registerCommonFallbackValues);
  tearDown(() {
    while (NotificationService.current.value != null) {
      NotificationService.dismiss();
    }
  });
  testWidgets('360px selection controls wrap and select only visible entries', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final rules = [
      fakeManagedRule(id: 1, exePath: 'a.exe', exeName: 'a.exe'),
      fakeManagedRule(id: 2, exePath: 'b.exe', exeName: 'b.exe'),
    ];
    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [managedRulesProvider.overrideWith(() => Rules(rules))],
        child: Consumer(
          builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            return MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 600),
                  textScaler: TextScaler.linear(1.6),
                ),
                child: const Scaffold(body: LeftPane()),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_enableAll, findsOneWidget);
    await tester.tap(_select);
    await tester.pumpAndSettle();
    container.read(searchProvider.notifier).state = 'a.exe';
    await tester.pumpAndSettle();
    // The bar's tri-state checkbox selects every visible entry.
    await tester.tap(
      find.descendant(
        of: find.byType(BatchActionBar),
        matching: find.byType(Checkbox),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(selectedRuleIdsProvider), {1});
    expect(tester.takeException(), isNull);
    // A normal focusable button can enter selection mode from the keyboard.
    container.read(multiSelectModeProvider.notifier).state = false;
    await tester.pumpAndSettle();
    Focus.of(tester.element(_select)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(multiSelectModeProvider), isTrue);
    expect(find.byType(BatchActionBar), findsOneWidget);
  });
  testWidgets(
    'enable-all includes search-hidden entries and retains failed selections',
    (tester) async {
      final ok = fakeManagedRule(id: 1, exePath: 'ok.exe', exeName: 'ok.exe');
      final bad = fakeManagedRule(
        id: 2,
        exePath: 'bad.exe',
        exeName: 'bad.exe',
      );
      final repo = MemoryRules([ok, bad]);
      final driver = MemoryDriver()..failPaths.add('bad.exe');
      final state = MockAppStateRepository();
      when(() => state.getValue(any())).thenAnswer((_) async => null);
      when(() => state.setValues(any())).thenAnswer((_) async {});
      when(() => state.setValue(any(), any())).thenAnswer((_) async {});
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            managedRulesRepositoryProvider.overrideWithValue(repo),
            nvapiServiceProvider.overrideWithValue(driver),
            appStateRepositoryProvider.overrideWithValue(state),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(home: Scaffold(body: LeftPane()));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      container.read(searchProvider.notifier).state = 'ok.exe';
      await tester.pumpAndSettle();
      await tester.tap(_enableAll);
      await tester.pumpAndSettle();
      expect(find.textContaining('hidden by search'), findsOneWidget);
      expect(find.textContaining('bad.exe'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
      await tester.pumpAndSettle();
      expect(container.read(selectedRuleIdsProvider), {2});
      expect(container.read(multiSelectModeProvider), isTrue);
      expect(
        (await repo.getRuleByExePath('ok.exe'))!.profileName,
        'Recreated profile',
      );
      expect(NotificationService.current.value?.message, contains('1 failed'));
      while (NotificationService.current.value != null) {
        NotificationService.dismiss();
      }
      await tester.pump();
    },
  );
  for (final tab in ['Managed', 'Detected', 'Defaults']) {
    testWidgets(
      '$tab last row remains clickable under wrapped queued notifications',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final rules = List.generate(
          20,
          (i) => fakeManagedRule(
            id: i + 1,
            exePath: 'a$i.exe',
            exeName: 'a$i.exe',
          ),
        );
        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [managedRulesProvider.overrideWith(() => Rules(rules))],
            child: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                return MaterialApp(
                  home: MediaQuery(
                    data: const MediaQueryData(
                      size: Size(360, 640),
                      textScaler: TextScaler.linear(1.5),
                    ),
                    child: const Scaffold(
                      body: Column(
                        children: [
                          NotificationArea(),
                          Expanded(child: LeftPane()),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        container
            .read(detectedRulesProvider.notifier)
            .setRules(
              rules
                  .map(
                    (r) => ExclusionRule.fromManagedRule(r).copyWith(
                      isManaged: false,
                      source: ExclusionSource.external,
                    ),
                  )
                  .toList(),
            );
        container
            .read(nvidiaDefaultsProvider.notifier)
            .setRules(
              rules
                  .map(
                    (r) => ExclusionRule.fromManagedRule(r).copyWith(
                      isManaged: false,
                      source: ExclusionSource.nvidiaDefault,
                    ),
                  )
                  .toList(),
            );
        await tester.ensureVisible(
          find.descendant(of: find.byType(TabBar), matching: find.text(tab)),
        );
        await tester.tap(
          find.descendant(of: find.byType(TabBar), matching: find.text(tab)),
        );
        await tester.pumpAndSettle();
        NotificationService.showSuccess(
          'Profiles updated. A long message should wrap and take its own measured space.',
        );
        NotificationService.showRestartTargetHint('the affected applications');
        NotificationService.showError(
          'Some profiles need another attempt.',
          actionLabel: 'Retry',
          onAction: () {},
        );
        await tester.pumpAndSettle();
        final list = find.byType(ListView).last;
        await tester.drag(list, const Offset(0, -5000));
        await tester.pumpAndSettle();
        final last = find.byType(RuleListTile).last;
        final noticeRect = tester.getRect(find.byType(NotificationArea));
        final rowRect = tester.getRect(last);
        expect(noticeRect.overlaps(rowRect), isFalse);
        await tester.tap(
          find.descendant(of: last, matching: find.text('a19.exe')),
        );
        await tester.pump();
        expect(container.read(selectedRuleProvider)?.exePath, 'a19.exe');
        NotificationService.dismiss();
        await tester.pumpAndSettle();
        expect(find.text('Retry'), findsOneWidget);
        await tester.tap(
          find.descendant(of: last, matching: find.text('a19.exe')),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        while (NotificationService.current.value != null) {
          NotificationService.dismiss();
        }
        await tester.pump();
      },
    );
  }
}
