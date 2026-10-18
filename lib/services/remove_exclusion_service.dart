import '../models/managed_rule.dart';
import '../models/remove_result.dart';
import '../models/rule_intent.dart';
import 'apply_exclusion_service.dart';
import 'managed_rules_repository.dart';
import 'nvapi_service.dart';

class RemoveExclusionService {
  final ManagedRulesRepository _repo;
  final ApplyExclusionService _apply;
  RemoveExclusionService(
    NvapiService nvapi,
    this._repo, [
    ApplyExclusionService? apply,
  ]) : _apply = apply ?? ApplyExclusionService(nvapi, _repo);

  Future<RemoveResult> removeExclusion(
    ManagedRule rule, {
    bool removeFromLocalDb = false,
  }) async {
    final outcome = await _apply.apply(
      rule.exePath,
      preFetchedExisting: rule,
      intentKind: RuleIntent.restoreDefault,
      operationLabel: 'restore default',
    );
    if (!outcome.success) return RemoveResult.failure(outcome.errorMessage!);
    if (removeFromLocalDb) {
      try {
        await _repo.deleteRuleByExePath(rule.exePath);
      } catch (e) {
        return RemoveResult.failure(
          'Driver default restored, but local removal failed: $e',
        );
      }
    }
    return RemoveResult(
      success: true,
      action: 'setting_restored',
      removedFromLocalDb: removeFromLocalDb,
    );
  }

  Future<RemoveResult> restoreDefault(ManagedRule rule) =>
      removeExclusion(rule);
}
