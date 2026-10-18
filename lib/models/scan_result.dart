import 'exclusion_rule.dart';

/// Raw rule tuple produced by `bridge_scan_exclusion_rules`. We keep the
/// live driver fields (e.g. `isPredefinedValid`, setting location) alongside
/// the flattened `ExclusionRule` the UI consumes, so classification logic
/// and reconciliation can rely on the same record without a second parse.
class ScannedRule {
  final bool settingPresent;
  final bool readSucceeded;
  bool get overrideCleared =>
      !settingPresent ||
      isCurrentPredefined ||
      const {
        'global_profile',
        'base_profile',
        'default_profile',
      }.contains(settingLocation);
  final String profileName;
  final bool profileIsPredefined;
  final String appExePath;
  final bool appIsPredefined;
  final int currentValue;
  final int predefinedValue;
  final bool isCurrentPredefined;
  final bool isPredefinedValid;
  final String settingLocation;

  const ScannedRule({
    this.settingPresent = true,
    this.readSucceeded = true,
    required this.profileName,
    required this.profileIsPredefined,
    required this.appExePath,
    required this.appIsPredefined,
    required this.currentValue,
    required this.predefinedValue,
    required this.isCurrentPredefined,
    required this.isPredefinedValid,
    required this.settingLocation,
  });

  factory ScannedRule.fromJson(Map<String, dynamic> json) {
    return ScannedRule(
      settingPresent: json['settingPresent'] as bool? ?? true,
      readSucceeded:
          (json['readSucceeded'] as bool? ?? true) &&
          (json['settingPresent'] == false ||
              _parseHex(json['currentValue']) != null),
      profileName: (json['profileName'] as String?) ?? '',
      profileIsPredefined: (json['profileIsPredefined'] as bool?) ?? false,
      appExePath: (json['appExePath'] as String?) ?? '',
      appIsPredefined: (json['appIsPredefined'] as bool?) ?? false,
      currentValue: _parseHex(json['currentValue']) ?? 0,
      predefinedValue: _parseHex(json['predefinedValue']) ?? 0,
      isCurrentPredefined: (json['isCurrentPredefined'] as bool?) ?? false,
      isPredefinedValid: (json['isPredefinedValid'] as bool?) ?? false,
      settingLocation: (json['settingLocation'] as String?) ?? 'unknown',
    );
  }

  String get exeName {
    if (appExePath.isEmpty) return profileName;
    final i = appExePath.lastIndexOf(RegExp(r'[\\/]'));
    if (i < 0) return appExePath;
    return appExePath.substring(i + 1);
  }

  ExclusionRule toExclusionRule({required ExclusionSource source}) {
    return ExclusionRule(
      exePath: appExePath,
      exeName: exeName,
      profileName: profileName,
      isManaged: source == ExclusionSource.managed,
      // Treat a rule as predefined if *either* the profile or the
      // application entry is flagged that way by NVAPI. A
      // user-attached app inside a predefined profile is not our
      // mess; neither is an NVIDIA-provided app row inside a user
      // profile. Without the `appIsPredefined` half, an NVIDIA-
      // shipped app row inside a non-predefined profile would render
      // as "external" / user-managed and invite the user to unadopt
      // or delete something the driver will just resurrect. Plan
      // F-40.
      isPredefined: profileIsPredefined || appIsPredefined,
      currentValue: currentValue,
      source: source,
    );
  }

  static int? _parseHex(dynamic raw) {
    if (raw is int) return raw >= 0 && raw <= 0xffffffff ? raw : null;
    if (raw is String) {
      final cleaned = raw.startsWith('0x') || raw.startsWith('0X')
          ? raw.substring(2)
          : raw;
      final value = int.tryParse(cleaned, radix: 16);
      return value != null && value >= 0 && value <= 0xffffffff ? value : null;
    }
    return null;
  }
}

/// Output of [ScanService.scanProfiles]. Split into categorised buckets so
/// the UI can hand each tab its own list without re-filtering.
class ScanResult {
  final List<ScannedRule> observations;
  final Map<String, ScannedRule> managedObservations;
  final Set<String> unknownManagedPaths;
  final String? driverVersion;
  final bool complete;
  final List<ExclusionRule> detectedRules;
  final List<ExclusionRule> nvidiaDefaults;
  final List<ExclusionRule> driftedManagedRules;
  final List<ExclusionRule> orphanedManagedRules;

  /// Base-profile setting state, if present. Treated as inherited behaviour
  /// by the UI; not attached to any specific exe.
  final ExclusionRule? baseProfileRule;

  /// The live driver value for every exe in the local "managed" list,
  /// keyed by `exePath`. Value is the raw DRS DWORD; `null` means the
  /// exe was not found in any profile (orphaned). Drives
  /// [profileExclusionStateProvider] and the green/grey status dot on
  /// the Managed tab.
  final Map<String, int?> managedExeLiveValues;

  final int totalProfilesScanned;
  final int totalSettingsFound;
  final Duration scanDuration;
  final String? error;

  /// Per-profile non-fatal issues encountered during the scan (e.g. a
  /// GetProfileInfo / GetSetting that returned a real NVAPI error
  /// rather than the benign "setting not present" code). The Dart
  /// side does not abort the scan — instead these strings are passed
  /// through so the UI can surface a "scan completed with warnings"
  /// banner (plan F-19).
  final List<String> warnings;

  const ScanResult({
    this.observations = const [],
    this.managedObservations = const {},
    this.unknownManagedPaths = const {},
    this.driverVersion,
    this.complete = true,
    this.detectedRules = const [],
    this.nvidiaDefaults = const [],
    this.driftedManagedRules = const [],
    this.orphanedManagedRules = const [],
    this.baseProfileRule,
    this.managedExeLiveValues = const {},
    this.totalProfilesScanned = 0,
    this.totalSettingsFound = 0,
    this.scanDuration = Duration.zero,
    this.error,
    this.warnings = const [],
  });

  factory ScanResult.error(String message) =>
      ScanResult(error: message, complete: false);

  bool get hasError => error != null;
}
