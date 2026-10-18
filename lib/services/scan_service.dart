import 'dart:async';
import 'dart:convert';

import '../constants/app_constants.dart';
import '../models/exclusion_rule.dart';
import '../models/attachment_identity.dart';
import '../models/rule_intent.dart';
import '../models/managed_rule.dart';
import '../models/scan_result.dart';
import 'managed_rules_repository.dart';
import 'nvapi_service.dart';

/// Orchestrates the full DRS scan described in
/// `plans/23-scan-profiles-feature.md`.
///
/// Concurrent scans are serialised via a simple guard; a second caller
/// receives the same future as the first in-flight call. The scan itself
/// runs on a worker isolate so the UI thread is never blocked. The
/// worker's DLL entry is serialised with every other NVAPI call via the
/// shared [NvapiService] bridge lock — see
/// [NvapiService.scanExclusionRulesJsonAsync].
class ScanService {
  final NvapiService _nvapi;
  final ManagedRulesRepository _repo;
  final int _settingId;

  Future<ScanResult>? _inflight;

  ScanService(
    this._nvapi,
    this._repo, {
    int settingId = AppConstants.captureSettingId,
  }) : _settingId = settingId;

  bool get isScanning => _inflight != null;

  /// Run a full DRS scan and return classified buckets.
  ///
  /// If [managedSnapshot] is provided, it is used verbatim for
  /// classification instead of re-querying the local DB. Reconciliation
  /// uses this to guarantee that the scan and the subsequent
  /// reconciliation pass see the same managed-rule set — a user clicking
  /// Unadopt mid-reconciliation would otherwise leave the two halves
  /// disagreeing about what's managed (F-06).
  Future<ScanResult> scanProfiles({List<ManagedRule>? managedSnapshot}) {
    final inflight = _inflight;
    if (inflight != null) return inflight;

    final future = _runScan(managedSnapshot: managedSnapshot);
    _inflight = future;
    return future.whenComplete(() => _inflight = null);
  }

  Future<ScanResult> _runScan({List<ManagedRule>? managedSnapshot}) async {
    final started = DateTime.now();
    String? json;
    try {
      json = await _nvapi.scanExclusionRulesJsonAsync(_settingId);
    } catch (e) {
      return ScanResult.error('Scan failed: $e');
    }

    if (json == null || json.isEmpty) {
      return ScanResult.error(
        'Scan returned no data. Is NVAPI initialised and a session open?',
      );
    }

    // Routes FormatException (bad JSON) and TypeError (right JSON,
    // wrong shape) through the same human-readable failure path so the
    // user gets "Malformed scan response" instead of a raw
    // dart:convert stack trace. Plan F-11.
    Map<String, dynamic> doc;
    try {
      doc = jsonDecode(json) as Map<String, dynamic>;
    } on FormatException catch (e) {
      return ScanResult.error('Scan returned malformed JSON: ${e.message}');
    } on TypeError catch (e) {
      return ScanResult.error('Scan returned JSON with unexpected shape: $e');
    }

    final error = doc['error'] as String?;
    if (error != null) {
      return ScanResult.error(error);
    }

    final durationMs =
        (doc['durationMs'] as num?)?.toInt() ?? _elapsedMs(started);
    final profilesScanned = (doc['profilesScanned'] as num?)?.toInt() ?? 0;
    final settingsFound = (doc['settingsFound'] as num?)?.toInt() ?? 0;

    final rawRules = (doc['rules'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>()
        .map(ScannedRule.fromJson)
        .toList();

    final baseRaw = doc['baseProfile'];
    final baseRule = baseRaw is Map<String, dynamic>
        ? ScannedRule.fromJson(baseRaw)
        : null;

    final warnings = (doc['warnings'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList(growable: false);

    final managedRules = managedSnapshot ?? await _repo.getAllRules();
    final classification = _classify(
      scanned: rawRules,
      managed: managedRules,
      complete: warnings.isEmpty && doc['complete'] != false,
    );

    return ScanResult(
      observations: rawRules,
      managedObservations: classification.observations,
      unknownManagedPaths: classification.unknown,
      complete: warnings.isEmpty && doc['complete'] != false,
      driverVersion: doc['driverVersion'] as String?,
      detectedRules: classification.detected,
      nvidiaDefaults: classification.defaults,
      driftedManagedRules: classification.drifted,
      orphanedManagedRules: classification.orphans,
      baseProfileRule: baseRule?.toExclusionRule(
        source: ExclusionSource.inherited,
      ),
      managedExeLiveValues: classification.managedLiveValues,
      totalProfilesScanned: profilesScanned,
      totalSettingsFound: settingsFound,
      scanDuration: Duration(milliseconds: durationMs),
      warnings: warnings,
    );
  }

  _ClassificationBuckets _classify({
    required List<ScannedRule> scanned,
    required List<ManagedRule> managed,
    required bool complete,
  }) {
    final detected = <ExclusionRule>[];
    final defaults = <ExclusionRule>[];
    final drifted = <ExclusionRule>[];
    final orphans = <ExclusionRule>[];
    final values = <String, int?>{};
    final observations = <String, ScannedRule>{};
    final unknown = <String>{};
    final owned = <ScannedRule>{};
    for (final rule in managed) {
      final path = normalizeWindowsPath(rule.exePath);
      var matches = scanned
          .where(
            (s) =>
                s.appExePath.isNotEmpty &&
                normalizeWindowsPath(s.appExePath) == path,
          )
          .toList();
      if (matches.isEmpty) {
        matches = scanned
            .where(
              (s) =>
                  isBareAttachment(s.appExePath) &&
                  s.appExePath.isNotEmpty &&
                  attachmentBasename(s.appExePath) ==
                      attachmentBasename(rule.exePath),
            )
            .toList();
      }
      if (matches.length != 1) {
        values[rule.exePath] = null;
        if (!complete || matches.length > 1) {
          unknown.add(rule.exePath);
        } else {
          orphans.add(ExclusionRule.fromManagedRule(rule));
        }
        continue;
      }
      final observation = matches.single;
      owned.add(observation);
      owned.addAll(
        scanned.where(
          (s) =>
              s.profileName == observation.profileName &&
              isBareAttachment(s.appExePath) &&
              attachmentBasename(s.appExePath) ==
                  attachmentBasename(rule.exePath),
        ),
      );
      observations[rule.exePath] = observation;
      if (!observation.readSucceeded) {
        values[rule.exePath] = null;
        unknown.add(rule.exePath);
        continue;
      }
      values[rule.exePath] = observation.currentValue;
      final matchesIntent = rule.intentKind == RuleIntent.restoreDefault
          ? observation.overrideCleared
          : observation.settingPresent &&
                rule.intendedValue == observation.currentValue;
      // Legacy zero could mean either explicit zero or restore default.
      if (rule.intentKind == RuleIntent.legacy) {
        unknown.add(rule.exePath);
      } else if (!matchesIntent) {
        // Driver attachments may be bare names; keep the managed path as key.
        drifted.add(
          ExclusionRule(
            exePath: rule.exePath,
            exeName: rule.exeName,
            profileName: observation.profileName,
            isManaged: true,
            isPredefined: observation.profileIsPredefined,
            currentValue: observation.currentValue,
            previousValue: rule.intendedValue,
            source: ExclusionSource.managed,
          ),
        );
      }
    }
    for (final s in scanned) {
      if (owned.contains(s) || !s.settingPresent || !s.readSucceeded) continue;
      if (s.isCurrentPredefined) {
        defaults.add(s.toExclusionRule(source: ExclusionSource.nvidiaDefault));
      } else {
        detected.add(s.toExclusionRule(source: ExclusionSource.external));
      }
    }
    detected.sort(_byExeThenProfile);
    defaults.sort(_byExeThenProfile);
    drifted.sort(_byExeThenProfile);
    orphans.sort(_byExeThenProfile);
    return _ClassificationBuckets(
      detected: detected,
      defaults: defaults,
      drifted: drifted,
      orphans: orphans,
      managedLiveValues: values,
      observations: observations,
      unknown: unknown,
    );
  }

  int _byExeThenProfile(ExclusionRule a, ExclusionRule b) {
    final byName = a.exeName.toLowerCase().compareTo(b.exeName.toLowerCase());
    if (byName != 0) return byName;
    return a.profileName.toLowerCase().compareTo(b.profileName.toLowerCase());
  }

  int _elapsedMs(DateTime started) =>
      DateTime.now().difference(started).inMilliseconds;
}

class _ClassificationBuckets {
  final Map<String, ScannedRule> observations;
  final Set<String> unknown;
  final List<ExclusionRule> detected;
  final List<ExclusionRule> defaults;
  final List<ExclusionRule> drifted;
  final List<ExclusionRule> orphans;
  final Map<String, int?> managedLiveValues;

  const _ClassificationBuckets({
    required this.observations,
    required this.unknown,
    required this.detected,
    required this.defaults,
    required this.drifted,
    required this.orphans,
    required this.managedLiveValues,
  });
}
