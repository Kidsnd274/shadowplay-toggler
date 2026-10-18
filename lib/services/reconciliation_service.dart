import '../models/reconciliation_result.dart';
import '../models/rule_intent.dart';
import 'app_state_repository.dart';
import 'managed_rules_repository.dart';
import 'scan_service.dart';

class ReconciliationKeys {
  ReconciliationKeys._();
  static const drsProfileHash =
      'drs_profile_hash'; // Legacy; never an alert trigger.
  static const driverVersion = 'verified_driver_version';
  static const lastReconcileAt = 'last_reconcile_at';
}

class ReconciliationService {
  final ScanService _scan;
  final ManagedRulesRepository _rulesRepo;
  final AppStateRepository _stateRepo;
  ReconciliationService(this._scan, this._rulesRepo, this._stateRepo);

  Future<ReconciliationResult> reconcile() async {
    final started = DateTime.now();
    try {
      final managed = await _rulesRepo.getAllRules();
      final scan = await _scan.scanProfiles(managedSnapshot: managed);
      if (scan.hasError) return ReconciliationResult.fatal(scan.error!);
      String? previous;
      final persistenceWarnings = <String>[];
      try {
        previous = await _stateRepo.getValue(ReconciliationKeys.driverVersion);
        if (scan.complete) {
          await _stateRepo.setValues({
            if (scan.driverVersion != null)
              ReconciliationKeys.driverVersion: scan.driverVersion!,
            ReconciliationKeys.lastReconcileAt: DateTime.now()
                .toIso8601String(),
          });
        }
      } catch (e) {
        persistenceWarnings.add(
          'Driver was scanned, but local baseline persistence failed: $e',
        );
      }
      final drifted = scan.driftedManagedRules.map((r) => r.exePath).toSet();
      final missing = scan.orphanedManagedRules.map((r) => r.exePath).toSet();
      final repairs = managed
          .where(
            (r) =>
                r.intentKind != RuleIntent.legacy &&
                (drifted.contains(r.exePath) ||
                    (missing.contains(r.exePath) &&
                        r.intentKind == RuleIntent.explicit)),
          )
          .length;
      return ReconciliationResult(
        previousDriverVersion: previous,
        currentDriverVersion: scan.complete ? scan.driverVersion : null,
        scan: scan,
        rulesInSync: managed
            .where(
              (r) =>
                  !drifted.contains(r.exePath) &&
                  !missing.contains(r.exePath) &&
                  !scan.unknownManagedPaths.contains(r.exePath),
            )
            .length,
        rulesDrifted: drifted.length,
        rulesOrphaned: missing.length,
        rulesNeedingReapply: scan.complete ? repairs : 0,
        managedExeLiveValues: scan.managedExeLiveValues,
        detectedExternalRules: scan.detectedRules,
        warnings: [
          ...scan.warnings,
          ...persistenceWarnings,
          if (scan.unknownManagedPaths.isNotEmpty)
            '${scan.unknownManagedPaths.length} managed '
                '${scan.unknownManagedPaths.length == 1 ? 'profile needs' : 'profiles need'} '
                'a quick review; see the notes in the Managed list.',
        ],
        duration: DateTime.now().difference(started),
      );
    } catch (e) {
      return ReconciliationResult.fatal('Reconciliation failed: $e');
    }
  }
}
