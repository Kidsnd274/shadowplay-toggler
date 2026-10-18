import 'detected_rules_provider.dart';
import 'nvidia_defaults_provider.dart';
import 'profile_exclusion_state_provider.dart';
import 'scan_provider.dart';
import 'reconciliation_provider.dart';
import 'managed_rules_provider.dart';
import '../services/notification_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/apply_exclusion_service.dart';
import 'database_provider.dart';
import 'nvapi_service_provider.dart';

/// Shared primitive for "apply the exclusion + persist the managed
/// row". Depended on by the Add-Program, Adopt, and Enable flows.
final applyExclusionServiceProvider = Provider<ApplyExclusionService>((ref) {
  var disposed = false;
  ref.onDispose(() => disposed = true);
  return ApplyExclusionService(
    ref.read(nvapiServiceProvider),
    ref.read(managedRulesRepositoryProvider),
    onOutcome: (outcome) async {
      if (disposed) return;
      // Publication belongs to the operation, so changing the selected row
      // or closing its editor cannot leave the other rows stale.
      final result = await ref.read(reconciliationServiceProvider).reconcile();
      if (disposed) return;
      final scan = result.scan;
      if (scan != null) {
        ref.read(lastScanResultProvider.notifier).state = scan;
        ref.read(lastReconciliationProvider.notifier).state = result;
        ref.read(detectedRulesProvider.notifier).setRules(scan.detectedRules);
        ref.read(nvidiaDefaultsProvider.notifier).setRules(scan.nvidiaDefaults);
        ref.read(profileExclusionStateProvider.notifier).hydrateFromScan(scan);
      } else {
        for (final path in {outcome.exePath, ...outcome.affectedPaths}) {
          ref
              .read(profileExclusionStateProvider.notifier)
              .setForExe(path, null);
        }
        NotificationService.showWarning(
          'Driver observation could not be refreshed: ${result.fatalError}',
        );
      }
      await ref.read(managedRulesProvider.notifier).refresh();
    },
  );
});
