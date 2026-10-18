import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/reconciliation_result.dart';
import '../providers/reconciliation_provider.dart';
import '../providers/selected_tab_provider.dart';

/// Reports actual driver-version changes separately from verified rule issues.
class ReconciliationBanner extends ConsumerStatefulWidget {
  const ReconciliationBanner({super.key});

  @override
  ConsumerState<ReconciliationBanner> createState() =>
      _ReconciliationBannerState();
}

class _ReconciliationBannerState extends ConsumerState<ReconciliationBanner> {
  // Banner dismissal is UI-local state. Storing it on the provider
  // (the old approach — `state = null` on dismiss) discarded the whole
  // reconciliation result and fought any other consumer that wanted
  // to read `drsResetDetected`, `warnings`, `duration`, etc. Plan F-27.
  bool _dismissed = false;
  ReconciliationResult? _lastSeen;

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(lastReconciliationProvider);

    // A new reconciliation run should always resurface the banner —
    // the previous dismissal was about an older event.
    if (!identical(result, _lastSeen)) {
      _lastSeen = result;
      _dismissed = false;
    }

    if (result == null || !result.needsAttention || _dismissed) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final color = theme.colorScheme.error;
    String plural(int n, String one, String many) => n == 1 ? one : many;
    // Only mention what actually happened; zero counts are noise.
    final parts = [
      if (result.driverVersionChanged)
        'NVIDIA driver updated (${result.previousDriverVersion} → '
            '${result.currentDriverVersion}).',
      if (result.rulesNeedingReapply > 0)
        '${result.rulesNeedingReapply} managed '
            '${plural(result.rulesNeedingReapply, 'profile was', 'profiles were')} '
            'changed outside this app.',
      if (result.rulesOrphaned > 0)
        '${result.rulesOrphaned} managed '
            '${plural(result.rulesOrphaned, 'profile is', 'profiles are')} '
            'missing from the driver.',
      ...result.warnings,
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: color.withValues(alpha: 0.15),
      child: Row(
        children: [
          Icon(Icons.refresh, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              parts.join(' '),
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
          TextButton(
            onPressed: _goToManaged,
            child: const Text('Open Managed Profiles'),
          ),
          TextButton(onPressed: _dismiss, child: const Text('Dismiss')),
        ],
      ),
    );
  }

  void _goToManaged() {
    ref.read(selectedTabProvider.notifier).state = LeftPaneTab.managed;
    _dismiss();
  }

  void _dismiss() {
    setState(() => _dismissed = true);
  }
}
