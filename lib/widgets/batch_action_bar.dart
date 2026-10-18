import '../models/rule_intent.dart';
import '../providers/scan_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/batch_result.dart';
import '../models/managed_rule.dart';
import '../providers/batch_provider.dart';
import '../providers/managed_rules_provider.dart';
import '../providers/multi_select_provider.dart';
import 'scan_controller.dart';
import '../providers/reconciliation_provider.dart';
import '../services/notification_service.dart';
import 'profile_scope_confirmation.dart';

/// Bottom action bar for multi-select mode on the Managed list.
///
/// Appears above the left-pane tabs when [multiSelectModeProvider] is on.
/// Shows the current selection count and [Enable All] / [Disable All] /
/// [Cancel] actions.
class BatchActionBar extends ConsumerStatefulWidget {
  const BatchActionBar({super.key});

  @override
  ConsumerState<BatchActionBar> createState() => _BatchActionBarState();
}

class _BatchActionBarState extends ConsumerState<BatchActionBar> {
  bool _busy = false;

  /// Block batch actions while a scan or reconciliation is running —
  /// see plan F-16.
  bool _assertBridgeFree() {
    if (!ref.read(bridgeBusyProvider)) return true;
    final reconciling = ref.read(isReconcilingProvider);
    final msg = reconciling
        ? 'Startup reconciliation is still running — try again in a moment.'
        : 'A scan is in progress — try again in a moment.';
    NotificationService.showInfo(msg);
    return false;
  }

  Future<void> _runBatch({
    required bool enable,
    bool allManaged = false,
    bool repair = false,
  }) async {
    if (!_assertBridgeFree()) return;
    final ids = ref.read(selectedRuleIdsProvider);
    final all = ref.read(managedRulesProvider).valueOrNull ?? const [];
    final selected = repair
        ? _repairable(all)
        : all
              .where((r) => allManaged || (r.id != null && ids.contains(r.id)))
              .toList();
    if (selected.isEmpty) {
      NotificationService.showInfo('No profiles selected.');
      return;
    }

    final verb = repair
        ? 'Repair saved intent for'
        : enable
        ? 'Enable exclusions for'
        : 'Restore defaults for';
    final confirmed = await confirmProfileScope(
      context,
      ref,
      paths: selected.map((r) => r.exePath).toList(),
      title:
          '$verb ${selected.length} profile${selected.length == 1 ? '' : 's'}?',
      message:
          '${allManaged ? 'All managed entries are included, even those hidden by search.' : 'Only selected entries are requested.'} '
          'Each setting affects every application attached to its NVIDIA profile, including unmanaged applications. '
          '${repair
              ? 'Apply each verified mismatch using its saved intent. Default and custom values are preserved.'
              : enable
              ? 'Apply capture exclusions.'
              : 'Restore NVIDIA defaults; a default may still exclude capture.'}\n\n'
          '${selected.map((r) => '${r.exePath} (${r.profileName})').join('\n')}',
    );
    if (!confirmed || !mounted || ref.read(bridgeBusyProvider)) return;

    setState(() => _busy = true);
    final mutationBusy = ref.read(isMutatingProvider.notifier);
    mutationBusy.state = true;
    try {
      final service = ref.read(batchServiceProvider);
      final result = repair
          ? await service.repair(selected)
          : enable
          ? await service.batchEnable(selected)
          : await service.batchDisable(selected);
      if (!mounted) return;
      _reportResult(result, verb: verb);
      await runScan(context, ref, silent: true);
      if (!mounted) return;
      final failedIds = selected
          .where((r) => result.didFailFor(r.exePath))
          .map((r) => r.id)
          .whereType<int>()
          .toSet();
      ref.read(selectedRuleIdsProvider.notifier).state = failedIds;
      ref.read(multiSelectModeProvider.notifier).state = failedIds.isNotEmpty;
    } finally {
      mutationBusy.state = false;
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _reportResult(BatchResult result, {required String verb}) {
    if (!result.hasFailures) {
      NotificationService.showSuccess(
        'Completed ${result.succeeded} of ${result.total} entries. Restart affected applications.',
      );
    } else {
      NotificationService.showError(
        'Completed ${result.succeeded} of ${result.total}. '
        '${result.failed} failed.',
        details: result.errors.join('\n'),
      );
    }
  }

  List<ManagedRule> _repairable(List<ManagedRule> rules) {
    final scan = ref.read(lastScanResultProvider);
    if (scan == null || !scan.complete) return [];
    final drifted = scan.driftedManagedRules.map((r) => r.exePath).toSet();
    final missing = scan.orphanedManagedRules.map((r) => r.exePath).toSet();
    return rules
        .where(
          (r) =>
              r.intentKind != RuleIntent.legacy &&
              (drifted.contains(r.exePath) ||
                  (missing.contains(r.exePath) &&
                      r.intentKind == RuleIntent.explicit)),
        )
        .toList();
  }

  Future<void> _selectAll() async {
    final all = ref.read(filteredManagedRulesProvider).valueOrNull ?? const [];
    final ids = all.map((r) => r.id).whereType<int>().toSet();
    ref.read(selectedRuleIdsProvider.notifier).state = ids;
  }

  void _clearSelection() {
    ref.read(selectedRuleIdsProvider.notifier).state = const {};
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ids = ref.watch(selectedRuleIdsProvider);
    final all =
        ref.watch(managedRulesProvider).valueOrNull ?? const <ManagedRule>[];
    final bridgeBusy = ref.watch(bridgeBusyProvider);
    final multiSelect = ref.watch(multiSelectModeProvider);
    final visible =
        ref.watch(filteredManagedRulesProvider).valueOrNull ??
        const <ManagedRule>[];
    final count = ids.length;
    final allSelected = count > 0 && visible.every((r) => ids.contains(r.id));
    final actionsLocked = _busy || bridgeBusy;
    ref.watch(lastScanResultProvider);
    final repairCount = _repairable(all).length;

    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton(
              onPressed: actionsLocked || all.isEmpty
                  ? null
                  : () => _runBatch(enable: true, allManaged: true),
              child: Text('Enable exclusions for all (${all.length})...'),
            ),
            if (repairCount > 0)
              TextButton(
                onPressed: actionsLocked
                    ? null
                    : () => _runBatch(
                        enable: true,
                        allManaged: true,
                        repair: true,
                      ),
                child: Text('Repair saved intent ($repairCount)'),
              ),
            if (!multiSelect)
              TextButton(
                onPressed: actionsLocked || all.isEmpty
                    ? null
                    : () => ref.read(multiSelectModeProvider.notifier).state =
                          true,
                child: const Text('Select'),
              ),
            if (multiSelect) ...[
              Text(
                '$count selected',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 12),
              TextButton(
                onPressed: _busy
                    ? null
                    : (allSelected ? _clearSelection : _selectAll),
                child: Text(allSelected ? 'Deselect all' : 'Select visible'),
              ),
              FilledButton.icon(
                onPressed: (actionsLocked || count == 0)
                    ? null
                    : () => _runBatch(enable: true),
                icon: const Icon(Icons.check_circle_outline, size: 16),
                label: const Text('Enable'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: (actionsLocked || count == 0)
                    ? null
                    : () => _runBatch(enable: false),
                icon: const Icon(Icons.remove_circle_outline, size: 16),
                label: const Text('Restore defaults'),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _busy ? null : () => exitMultiSelect(ref),
                child: const Text('Cancel'),
              ),
            ],
            if (_busy) ...[
              const SizedBox(width: 8),
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
