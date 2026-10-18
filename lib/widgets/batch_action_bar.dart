import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/batch_result.dart';
import '../models/managed_rule.dart';
import '../models/rule_intent.dart';
import '../providers/batch_provider.dart';
import '../providers/managed_rules_provider.dart';
import '../providers/multi_select_provider.dart';
import '../providers/reconciliation_provider.dart';
import '../providers/scan_provider.dart';
import '../services/notification_service.dart';
import 'profile_scope_confirmation.dart';
import 'scan_controller.dart';

/// Managed entries whose verified driver state no longer matches their
/// saved setting. Legacy entries are excluded: their intent is unknown.
List<ManagedRule> repairableManagedRules(WidgetRef ref, List<ManagedRule> all) {
  final scan = ref.read(lastScanResultProvider);
  if (scan == null || !scan.complete) return const [];
  final drifted = scan.driftedManagedRules.map((r) => r.exePath).toSet();
  final missing = scan.orphanedManagedRules.map((r) => r.exePath).toSet();
  return all
      .where(
        (r) =>
            r.intentKind != RuleIntent.legacy &&
            (drifted.contains(r.exePath) ||
                (missing.contains(r.exePath) &&
                    r.intentKind == RuleIntent.explicit)),
      )
      .toList();
}

/// Confirm and run a batch enable / restore / repair on the Managed list.
///
/// [allManaged] targets every managed entry, including those hidden by
/// search; otherwise the current selection. Failed entries stay selected
/// so the user can retry them.
Future<void> runManagedBatch(
  BuildContext context,
  WidgetRef ref, {
  required bool enable,
  bool allManaged = false,
  bool repair = false,
}) async {
  // Block batch actions while a scan or reconciliation is running —
  // see plan F-16.
  if (ref.read(bridgeBusyProvider)) {
    NotificationService.showInfo(
      ref.read(isReconcilingProvider)
          ? 'Startup reconciliation is still running — try again in a moment.'
          : 'A scan is in progress — try again in a moment.',
    );
    return;
  }
  final ids = ref.read(selectedRuleIdsProvider);
  final all = ref.read(managedRulesProvider).valueOrNull ?? const [];
  final selected = repair
      ? repairableManagedRules(ref, all)
      : all
            .where((r) => allManaged || (r.id != null && ids.contains(r.id)))
            .toList();
  if (selected.isEmpty) {
    NotificationService.showInfo('No profiles selected.');
    return;
  }

  final verb = repair
      ? 'Repair'
      : enable
      ? 'Enable exclusions for'
      : 'Restore defaults for';
  final action = repair
      ? 'Re-apply the saved setting to each profile that was changed '
            'outside this app. Default and custom values are preserved.'
      : enable
      ? 'Turn the capture exclusion on for these profiles.'
      : 'Clear the override on these profiles. An NVIDIA default may '
            'still exclude capture.';
  final scope = allManaged && !repair
      ? ' All managed profiles are included, even those hidden by search.'
      : '';
  final confirmed = await confirmProfileScope(
    context,
    ref,
    paths: selected.map((r) => r.exePath).toList(),
    title:
        '$verb ${selected.length} profile${selected.length == 1 ? '' : 's'}?',
    message: '$action$scope',
  );
  if (!confirmed || !context.mounted || ref.read(bridgeBusyProvider)) return;

  final mutationBusy = ref.read(isMutatingProvider.notifier);
  mutationBusy.state = true;
  BatchResult result;
  try {
    final service = ref.read(batchServiceProvider);
    result = repair
        ? await service.repair(selected)
        : enable
        ? await service.batchEnable(selected)
        : await service.batchDisable(selected);
  } finally {
    mutationBusy.state = false;
  }
  _reportResult(
    result,
    done: repair
        ? 'Repaired'
        : enable
        ? 'Enabled exclusions for'
        : 'Restored defaults for',
  );
  if (!context.mounted) return;
  await runScan(context, ref, silent: true);
  final failedIds = selected
      .where((r) => result.didFailFor(r.exePath))
      .map((r) => r.id)
      .whereType<int>()
      .toSet();
  ref.read(selectedRuleIdsProvider.notifier).state = failedIds;
  ref.read(multiSelectModeProvider.notifier).state = failedIds.isNotEmpty;
}

void _reportResult(BatchResult result, {required String done}) {
  if (!result.hasFailures) {
    NotificationService.showSuccess(
      '$done ${result.succeeded} of ${result.total} profiles. '
      'Restart affected applications for changes to take effect.',
    );
  } else {
    NotificationService.showError(
      '$done ${result.succeeded} of ${result.total} profiles. '
      '${result.failed} failed.',
      details: result.errors.join('\n'),
    );
  }
}

/// Managed-list actions shown at the end of the search row, so they cost
/// no vertical space: Repair (only when needed), Enable all, Select.
class ManagedListActions extends ConsumerWidget {
  const ManagedListActions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final all =
        ref.watch(managedRulesProvider).valueOrNull ?? const <ManagedRule>[];
    final locked = ref.watch(bridgeBusyProvider);
    final multiSelect = ref.watch(multiSelectModeProvider);
    ref.watch(lastScanResultProvider);
    final repairCount = repairableManagedRules(ref, all).length;
    final disabled = locked || all.isEmpty;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (repairCount > 0)
          IconButton(
            tooltip:
                'Repair $repairCount profile${repairCount == 1 ? '' : 's'} '
                'changed outside this app',
            onPressed: locked
                ? null
                : () => runManagedBatch(
                    context,
                    ref,
                    enable: true,
                    allManaged: true,
                    repair: true,
                  ),
            icon: Badge.count(
              count: repairCount,
              backgroundColor: const Color(0xFFFFB74D),
              textColor: Colors.black,
              child: const Icon(Icons.build_outlined, size: 18),
            ),
          ),
        IconButton(
          tooltip:
              'Enable exclusions for all ${all.length} managed profiles '
              '(including any hidden by search)',
          onPressed: disabled
              ? null
              : () => runManagedBatch(
                  context,
                  ref,
                  enable: true,
                  allManaged: true,
                ),
          icon: const Icon(Icons.done_all, size: 18),
        ),
        IconButton(
          tooltip: multiSelect ? 'Stop selecting' : 'Select profiles',
          isSelected: multiSelect,
          onPressed: disabled
              ? null
              : () => multiSelect
                    ? exitMultiSelect(ref)
                    : ref.read(multiSelectModeProvider.notifier).state = true,
          icon: const Icon(Icons.checklist, size: 18),
          selectedIcon: Icon(
            Icons.checklist,
            size: 18,
            color: theme.colorScheme.primary,
          ),
        ),
      ],
    );
  }
}

/// Contextual bar shown above the Managed list while selecting. A
/// tri-state checkbox selects or clears every visible entry.
class BatchActionBar extends ConsumerWidget {
  const BatchActionBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(multiSelectModeProvider)) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final ids = ref.watch(selectedRuleIdsProvider);
    final visible =
        ref.watch(filteredManagedRulesProvider).valueOrNull ??
        const <ManagedRule>[];
    final busy = ref.watch(isMutatingProvider);
    final locked = ref.watch(bridgeBusyProvider);
    final count = ids.length;
    final visibleIds = visible.map((r) => r.id).whereType<int>().toSet();
    final selectedVisible = visibleIds.where(ids.contains).length;
    final allVisible =
        visibleIds.isNotEmpty && selectedVisible == visibleIds.length;

    final selectAll = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Checkbox(
          tristate: true,
          value: allVisible ? true : (selectedVisible == 0 ? false : null),
          onChanged: busy
              ? null
              : (_) => ref.read(selectedRuleIdsProvider.notifier).state =
                    allVisible ? const {} : visibleIds,
        ),
        Text(
          '$count selected',
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
    // Compact buttons so the whole bar fits one row at the default pane
    // width (about a third of the window).
    const compact = EdgeInsets.symmetric(horizontal: 12);
    final enable = FilledButton.icon(
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: compact,
      ),
      onPressed: (locked || count == 0)
          ? null
          : () => runManagedBatch(context, ref, enable: true),
      icon: const Icon(Icons.check_circle_outline, size: 16),
      label: const Text('Enable'),
    );
    final restore = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: compact,
      ),
      onPressed: (locked || count == 0)
          ? null
          : () => runManagedBatch(context, ref, enable: false),
      icon: const Icon(Icons.remove_circle_outline, size: 16),
      label: const Text('Restore defaults'),
    );
    final cancel = IconButton(
      tooltip: 'Stop selecting',
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      onPressed: busy ? null : () => exitMultiSelect(ref),
      icon: const Icon(Icons.close),
    );
    const spinner = SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(strokeWidth: 2),
    );

    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        // Left inset lines the checkbox up with the row checkboxes below.
        padding: const EdgeInsets.fromLTRB(2, 4, 6, 4),
        // v1.0.1's single row when it fits; otherwise the selection
        // controls and the actions take a row each instead of overflowing.
        child: OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.start,
          spacing: 8,
          overflowSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: selectAll),
                if (busy) ...[const SizedBox(width: 8), spinner],
              ],
            ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [enable, restore, cancel],
            ),
          ],
        ),
      ),
    );
  }
}
