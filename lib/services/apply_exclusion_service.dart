import '../constants/app_constants.dart';
import '../constants/nvapi_status.dart';
import '../models/attachment_identity.dart';
import '../models/managed_rule.dart';
import '../models/rule_intent.dart';
import '../models/scan_result.dart';
import 'managed_rules_repository.dart';
import 'nvapi_service.dart';
import 'scan_service.dart';

class ApplyExclusionOutcome {
  const ApplyExclusionOutcome({
    required this.success,
    required this.exePath,
    this.errorMessage,
    this.updatedRule,
    this.profileName,
    this.profileWasPredefined = false,
    this.profileWasCreated = false,
    this.alreadyAttached = false,
    this.exclusionAlreadyApplied = false,
    this.previousValue,
    this.driverUpdated = false,
    this.snapshot,
    this.affectedPaths = const [],
  });
  final bool success;
  final String exePath;
  final String? errorMessage;
  final ManagedRule? updatedRule;
  final String? profileName;
  final bool profileWasPredefined;
  final bool profileWasCreated;
  final bool alreadyAttached;
  final bool exclusionAlreadyApplied;
  final int? previousValue;
  final bool driverUpdated;
  final ScanResult? snapshot;
  final List<String> affectedPaths;
}

/// Shared profile mutation and verified local persistence for all write flows.
class ApplyExclusionService {
  ApplyExclusionService(this._nvapi, this._repo, {this.onOutcome});
  final Future<void> Function(ApplyExclusionOutcome)? onOutcome;
  final NvapiService _nvapi;
  final ManagedRulesRepository _repo;
  static Future<void> _tail = Future.value();

  Future<ApplyExclusionOutcome> apply(
    String exePath, {
    ManagedRule? preFetchedExisting,
    String operationLabel = 'apply exclusion',
    int value = AppConstants.captureDisableValue,
    RuleIntent intentKind = RuleIntent.explicit,
    bool preserveSharedIntent = false,
  }) async {
    final previous = _tail;
    final operation = previous
        .then(
          (_) => _apply(
            exePath,
            preFetchedExisting: preFetchedExisting,
            operationLabel: operationLabel,
            value: value,
            intentKind: intentKind,
            preserveSharedIntent: preserveSharedIntent,
          ),
        )
        .then((outcome) async {
          await onOutcome?.call(outcome);
          return outcome;
        });
    _tail = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<ApplyExclusionOutcome> _apply(
    String exePath, {
    ManagedRule? preFetchedExisting,
    required String operationLabel,
    required int value,
    required RuleIntent intentKind,
    required bool preserveSharedIntent,
  }) async {
    bool driverUpdated = false;
    ScanResult? after;
    List<String> affectedPaths = [exePath];
    try {
      if (value < 0 || value > 0xffffffff || intentKind == RuleIntent.legacy) {
        throw StateError(
          'Review legacy intent before applying a valid DWORD or restoring default.',
        );
      }
      final all = await _repo.getAllRules();
      final existing =
          await _repo.getRuleByExePath(exePath) ?? preFetchedExisting;
      exePath = existing?.exePath ?? exePath;
      final now = DateTime.now();
      final seed =
          existing ??
          ManagedRule(
            exePath: exePath,
            exeName: exePath.split(RegExp(r'[\\/]')).last,
            profileName: '',
            profileWasPredefined: false,
            profileWasCreated: false,
            intendedValue: value,
            createdAt: now,
            updatedAt: now,
          );
      final watched = [...all.where((r) => r.exePath != exePath), seed];
      final scan = ScanService(_nvapi, _repo);
      final before = await scan.scanProfiles(managedSnapshot: watched);
      if (!before.complete || before.hasError) {
        throw StateError(
          before.error ??
              'Inventory incomplete. Refresh before changing profiles.',
        );
      }
      final observed = before.managedObservations[exePath];
      if ((observed == null && before.unknownManagedPaths.contains(exePath)) ||
          (observed != null && !observed.readSucceeded)) {
        throw StateError('Current setting could not be verified.');
      }
      final targetName = observed?.profileName ?? attachmentBasename(exePath);
      final siblings = watched
          .where(
            (r) =>
                r.exePath == exePath ||
                ((observed != null ||
                        intentKind != RuleIntent.restoreDefault) &&
                    before.managedObservations[r.exePath]?.profileName
                            .toLowerCase() ==
                        targetName.toLowerCase()),
          )
          .toList();
      affectedPaths = siblings.map((r) => r.exePath).toList();
      if (preserveSharedIntent &&
          siblings.any(
            (r) =>
                r.exePath != exePath &&
                (r.intentKind != intentKind ||
                    (intentKind == RuleIntent.explicit &&
                        r.intendedValue != value)),
          )) {
        throw StateError(
          'Conflicting saved intent on a shared profile. Review its managed entries first.',
        );
      }
      final alreadyCorrect =
          observed != null &&
          (intentKind == RuleIntent.restoreDefault
              ? observed.overrideCleared
              : observed.settingPresent && observed.currentValue == value);
      Map<String, dynamic>? response;
      if (!alreadyCorrect) {
        response = intentKind == RuleIntent.restoreDefault
            ? await _nvapi.clearExclusion(exePath)
            : value == AppConstants.captureDisableValue
            ? await _nvapi.applyExclusion(exePath)
            : await _nvapi.applyDword(exePath, value);
        if (response?['success'] != true) {
          throw StateError(
            humanizeNvapiStatus(
              (response?['nvapiStatus'] as num?)?.toInt(),
              response?['error'] as String? ?? 'Driver write failed',
            ),
          );
        }
        driverUpdated = true;
      }
      after = await scan.scanProfiles(managedSnapshot: watched);
      final effective = after.managedObservations[exePath];
      final missingClear =
          intentKind == RuleIntent.restoreDefault &&
          after.orphanedManagedRules.any((r) => r.exePath == exePath);
      final verified =
          after.complete &&
          !after.hasError &&
          (missingClear ||
              (effective != null &&
                  effective.readSucceeded &&
                  (intentKind == RuleIntent.restoreDefault
                      ? effective.overrideCleared
                      : effective.settingPresent &&
                            effective.currentValue == value)));
      if (!verified) {
        throw StateError(
          'Driver outcome could not be verified. Refresh and retry.',
        );
      }
      final profileName = effective?.profileName ?? seed.profileName;
      // Include any managed attachments newly resolved to the actual write target.
      final affected = watched
          .where(
            (r) =>
                siblings.any((s) => s.exePath == r.exePath) ||
                (effective != null &&
                    after!.managedObservations[r.exePath]?.profileName ==
                        profileName),
          )
          .toList();
      final updated = affected.map((r) {
        final live = after!.managedObservations[r.exePath];
        return r.copyWith(
          profileName: live?.profileName ?? profileName,
          attachmentPath: live?.appExePath,
          profileWasPredefined: live?.profileIsPredefined,
          profileWasCreated:
              (response?['profileWasCreated'] as bool?) ?? r.profileWasCreated,
          intendedValue: intentKind == RuleIntent.restoreDefault ? 0 : value,
          intentKind: intentKind,
          previousValue: before.managedExeLiveValues[r.exePath],
          updatedAt: now,
        );
      }).toList();
      try {
        await _repo.saveRules(updated);
      } catch (e) {
        return ApplyExclusionOutcome(
          success: false,
          exePath: exePath,
          driverUpdated: driverUpdated,
          snapshot: after,
          errorMessage:
              'Driver verified, but saving local intent failed: $e. Retry this action.',
          affectedPaths: affected.map((r) => r.exePath).toList(),
        );
      }
      return ApplyExclusionOutcome(
        success: true,
        exePath: exePath,
        updatedRule: updated.firstWhere((r) => r.exePath == exePath),
        profileName: profileName,
        profileWasPredefined: effective?.profileIsPredefined ?? false,
        profileWasCreated: response?['profileWasCreated'] as bool? ?? false,
        alreadyAttached: observed != null,
        exclusionAlreadyApplied: alreadyCorrect,
        previousValue: observed?.currentValue,
        driverUpdated: driverUpdated,
        snapshot: after,
        affectedPaths: affected.map((r) => r.exePath).toList(),
      );
    } catch (e) {
      return ApplyExclusionOutcome(
        success: false,
        exePath: exePath,
        driverUpdated: driverUpdated,
        snapshot: after,
        errorMessage: 'Failed to $operationLabel: $e',
        affectedPaths: affectedPaths,
      );
    }
  }
}
