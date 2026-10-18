import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadowplay_toggler/models/rules_export.dart';
import 'package:shadowplay_toggler/providers/database_provider.dart';
import 'package:shadowplay_toggler/providers/reconciliation_provider.dart';
import 'package:shadowplay_toggler/providers/rules_export_provider.dart';
import 'package:shadowplay_toggler/screens/settings_screen.dart';
import 'package:shadowplay_toggler/services/rules_export_service.dart';

import 'services/memory_driver.dart';

class _PendingImport extends Fake implements RulesExportService {
  final completion = Completer<RulesImportResult>();
  @override
  Future<String> preview(String filePath) async => 'One rule';
  @override
  Future<RulesImportResult> importFromFile(
    String filePath, {
    bool skipMissingFiles = true,
  }) => completion.future;
}

void main() {
  testWidgets('leaving Settings during import releases operation flags', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('miguelruivo.flutter.plugins.filepicker'),
      (_) async => [
        {'path': 'rules.json', 'name': 'rules.json', 'size': 0},
      ],
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('miguelruivo.flutter.plugins.filepicker'),
        null,
      );
    });
    final service = _PendingImport();
    final container = ProviderContainer(
      overrides: [
        managedRulesRepositoryProvider.overrideWithValue(MemoryRules()),
        rulesExportServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SettingsScreen(),
                  ),
                ),
                child: const Text('Open Settings'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Import from JSON…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import from JSON…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(FilledButton, 'Import'));
    await tester.pump();
    expect(container.read(isMutatingProvider), isTrue);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    service.completion.complete(
      const RulesImportResult(
        total: 0,
        imported: 0,
        alreadyManaged: 0,
        skippedMissingFile: 0,
        failed: 0,
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(isMutatingProvider), isFalse);
    expect(container.read(isExportingOrImportingRulesProvider), isFalse);
    expect(tester.takeException(), isNull);
  });
}
