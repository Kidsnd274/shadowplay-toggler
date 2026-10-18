import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/reconciliation_result.dart';
import '../services/reconciliation_service.dart';
import 'database_provider.dart';
import 'scan_provider.dart';

final reconciliationServiceProvider = Provider<ReconciliationService>((ref) {
  return ReconciliationService(
    ref.read(scanServiceProvider),
    ref.read(managedRulesRepositoryProvider),
    ref.read(appStateRepositoryProvider),
  );
});

/// True while the startup reconciliation pass is running. The toolbar
/// uses this to show a "Reconciling…" indicator without blocking the
/// first frame of the UI.
///
/// Code that needs the scan + reconciliation picture together should
/// prefer `scanStateProvider` (see `scan_state_provider.dart`) over
/// reading this and [isScanningProvider] independently.
final isReconcilingProvider = StateProvider<bool>((ref) => false);

/// The most recent reconciliation outcome. Null until the first startup
/// pass completes. Drives the passive "driver change detected" banner.
/// Per-profile state is published separately into
/// [profileExclusionStateProvider] so widgets can read live exclusion
/// state without depending on the reconciliation result staying around.
final lastReconciliationProvider = StateProvider<ReconciliationResult?>(
  (ref) => null,
);

/// True while any NVAPI-touching background job is running — specifically
/// a full-DRS scan worker isolate or the startup reconciliation pass. UI
/// actions that call into the single shared bridge session must gate on
/// this until a proper dispatcher lands (see plan F-01 / F-15). The DLL's
/// static error / backup-path buffers are not re-entrant, so allowing
/// concurrent bridge entry from the main thread while the worker is mid-
/// scan can corrupt the error channel or the session itself.
///
/// Equivalent to `ref.watch(scanStateProvider).isBusy`; retained as a
/// standalone provider so the common "disable this button" gate can be
/// a single-line `ref.watch` without pulling in the aggregate.
final bridgeBusyProvider = Provider<bool>((ref) {
  final scanning = ref.watch(isScanningProvider);
  final reconciling = ref.watch(isReconcilingProvider);
  return scanning || reconciling || ref.watch(isMutatingProvider);
});

final isMutatingProvider = StateProvider<bool>((ref) => false);
