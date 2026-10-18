import 'dart:convert';
import 'package:mocktail/mocktail.dart';
import 'package:shadowplay_toggler/models/managed_rule.dart';
import 'package:shadowplay_toggler/models/attachment_identity.dart';
import 'package:shadowplay_toggler/services/managed_rules_repository.dart';
import 'package:shadowplay_toggler/services/nvapi_service.dart';

class MemoryRules extends Fake implements ManagedRulesRepository {
  final List<ManagedRule> rows;
  bool failSave = false;
  MemoryRules([List<ManagedRule> initial = const []]) : rows = [...initial];
  @override
  Future<List<ManagedRule>> getAllRules() async => [...rows];
  @override
  Future<ManagedRule?> getRuleByExePath(String path) async {
    for (final row in rows) {
      if (normalizeWindowsPath(row.exePath) == normalizeWindowsPath(path)) {
        return row;
      }
    }
    return null;
  }

  @override
  Future<void> saveRules(List<ManagedRule> rules) async {
    if (failSave) throw StateError('database unavailable');
    for (final r in rules) {
      await insertRule(r);
    }
  }

  @override
  Future<int> insertRule(ManagedRule rule) async {
    if (failSave) throw StateError('database unavailable');
    rows.removeWhere(
      (r) =>
          normalizeWindowsPath(r.exePath) == normalizeWindowsPath(rule.exePath),
    );
    rows.add(rule);
    return rule.id ?? rows.length;
  }

  @override
  Future<void> deleteRules(List<ManagedRule> rules) async {
    if (failSave) throw StateError('database unavailable');
    for (final r in rules) {
      await deleteRuleByExePath(r.exePath);
    }
  }

  @override
  Future<void> deleteRuleByExePath(String path) async =>
      rows.removeWhere((r) => r.exePath == path);
  @override
  Future<void> deleteRule(int id) async => rows.removeWhere((r) => r.id == id);
}

class DriverProfile {
  String name;
  List<String> apps;
  int? value;
  int? predefined;
  bool restored;
  bool readSucceeded;
  DriverProfile(
    this.name,
    this.apps,
    this.value, {
    this.predefined,
    this.restored = false,
    this.readSucceeded = true,
  });
}

class MemoryDriver extends Fake implements NvapiService {
  final List<DriverProfile> profiles;
  final Set<String> failPaths = {};
  int writes = 0;
  bool complete = true;
  String version = '60000 / main';
  MemoryDriver([List<DriverProfile> initial = const []])
    : profiles = [...initial];
  DriverProfile? find(String path) {
    for (final p in profiles) {
      if (p.apps.any(
        (a) =>
            normalizeWindowsPath(a) == normalizeWindowsPath(path) ||
            isBareAttachment(a) &&
                attachmentBasename(a) == attachmentBasename(path),
      )) {
        return p;
      }
    }
    return null;
  }

  @override
  Future<String?> scanExclusionRulesJsonAsync(int settingId) async =>
      jsonEncode({
        'complete': complete,
        'driverVersion': version,
        'warnings': complete ? [] : ['injected enumeration failure'],
        'rules': [
          for (final p in profiles)
            for (final app in p.apps)
              {
                'profileName': p.name,
                'appExePath': app,
                'currentValue': p.value ?? 0,
                'settingPresent': p.value != null,
                'readSucceeded': p.readSucceeded,
                'profileIsPredefined': p.predefined != null,
                'predefinedValue': p.predefined ?? 0,
                'isPredefinedValid': p.predefined != null,
                'isCurrentPredefined': p.restored,
                'settingLocation': 'current_profile',
              },
        ],
      });
  @override
  Future<Map<String, dynamic>?> findApplication(String path) async {
    final profile = find(path);
    return profile == null
        ? {'found': false}
        : {'found': true, 'profileName': profile.name};
  }

  @override
  Future<Map<String, dynamic>?> applyExclusion(String path) =>
      applyDword(path, 0x10000000);
  @override
  Future<Map<String, dynamic>?> applyDword(String path, int value) async {
    if (failPaths.contains(path)) {
      return {'success': false, 'error': 'injected write failure'};
    }
    writes++;
    var p = find(path);
    final created = p == null;
    if (p == null) {
      p = DriverProfile('Recreated profile', [path], null);
      profiles.add(p);
    }
    p.value = value;
    p.restored = false;
    return {
      'success': true,
      'profileName': p.name,
      'profileWasCreated': created,
    };
  }

  @override
  Future<Map<String, dynamic>?> clearExclusion(String path) async {
    if (failPaths.contains(path)) {
      return {'success': false, 'error': 'injected clear failure'};
    }
    writes++;
    final p = find(path);
    if (p == null) return {'success': true, 'action': 'not_found'};
    p.value = p.predefined;
    p.restored = true;
    return {
      'success': true,
      'action': p.predefined == null ? 'deleted' : 'restored',
    };
  }

  @override
  Future<Map<String, dynamic>?> deleteProfile(String name) async {
    profiles.removeWhere((p) => p.name == name);
    writes++;
    return {'success': true};
  }
}
