import '../models/batch_result.dart';
import '../models/managed_rule.dart';
import '../models/rule_intent.dart';
import 'apply_exclusion_service.dart';
import 'managed_rules_repository.dart';
import 'nvapi_service.dart';
import 'remove_exclusion_service.dart';

class BatchService {
  final ApplyExclusionService _apply;
  BatchService(
    NvapiService nvapi,
    RemoveExclusionService remove,
    ManagedRulesRepository repo, [
    ApplyExclusionService? apply,
  ]) : _apply = apply ?? ApplyExclusionService(nvapi, repo);

  Future<BatchResult> batchEnable(List<ManagedRule> rules) => _run(rules, true);
  Future<BatchResult> batchDisable(List<ManagedRule> rules) =>
      _run(rules, false);

  Future<BatchResult> repair(List<ManagedRule> rules) => _run(rules, null);

  Future<BatchResult> _run(List<ManagedRule> rules, bool? enable) async {
    final errors = <String, String>{};
    final completed = <String>{};
    for (final rule in rules) {
      if (completed.contains(rule.exePath)) continue;
      final result = await _apply.apply(
        rule.exePath,
        preFetchedExisting: rule,
        intentKind: enable == null
            ? rule.intentKind
            : enable
            ? RuleIntent.explicit
            : RuleIntent.restoreDefault,
        value: enable == null ? rule.intendedValue : 0x10000000,
        preserveSharedIntent: enable == null,
        operationLabel: enable == null
            ? 'repair saved intent'
            : enable
            ? 'enable exclusion'
            : 'restore default',
      );
      final paths = {rule.exePath, ...result.affectedPaths};
      for (final affected in rules.where((r) => paths.contains(r.exePath))) {
        completed.add(affected.exePath);
        if (!result.success) {
          errors[affected.exePath] = result.errorMessage ?? 'Unknown failure';
        }
      }
    }
    return BatchResult(
      total: rules.length,
      succeeded: rules.length - errors.length,
      failed: errors.length,
      errorsByExePath: errors,
      errors: errors.entries.map((e) => '${e.key}: ${e.value}').toList(),
    );
  }
}
