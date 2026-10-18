import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/rules_export.dart';
import 'apply_exclusion_service.dart';
import 'nvapi_service.dart';
import '../models/managed_rule.dart';
import '../models/rule_intent.dart';
import '../models/attachment_identity.dart';
import 'managed_rules_repository.dart';

/// Versioned intent exports. Existing entries are preserved; legacy entries
/// are imported for review without driver writes. Explicit/default entries
/// use the same verified mutation path as interactive actions.
class RulesExportService {
  final ManagedRulesRepository _repo;
  final ApplyExclusionService _apply;
  final NvapiService _nvapi;
  final String? _appVersion;

  RulesExportService(this._repo, this._apply, this._nvapi, {String? appVersion})
    : _appVersion = appVersion;

  /// Write the current managed-rules table to [filePath] as a pretty-printed
  /// JSON document. Returns the number of rules written.
  Future<int> exportToFile(String filePath) async {
    final rules = await _repo.getAllRules();
    final doc = RulesExportDocument(
      schemaVersion: RulesExportDocument.currentSchemaVersion,
      format: RulesExportDocument.formatId,
      exportedAt: DateTime.now().toUtc(),
      appVersion: _appVersion,
      rules: rules
          .map(
            (r) => RulesExportEntry(
              exePath: r.exePath,
              exeName: r.exeName,
              profileName: r.profileName,
              profileWasPredefined: r.profileWasPredefined,
              intendedValue: r.intendedValue,
              intentKind: r.intentKind,
              attachmentPath: r.attachmentPath,
            ),
          )
          .toList(),
    );

    final encoder = const JsonEncoder.withIndent('  ');
    final json = encoder.convert(doc.toJson());
    await File(filePath).writeAsString(json, flush: true);
    return rules.length;
  }

  Future<RulesExportDocument> readDocument(String filePath) async {
    final raw = await File(filePath).readAsString();
    // Convert dart:convert's raw FormatException into a user-friendly
    // message. The default one quotes the offending character index
    // plus a slice of the file, which is noise for anyone who isn't
    // reading it in a hex editor. Plan F-11 extends this treatment to
    // every JSON entry point in the app.
    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (e) {
      throw FormatException(
        'The selected file is not a valid JSON document: ${e.message}',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected a JSON object at the top level.');
    }
    final RulesExportDocument doc;
    try {
      doc = RulesExportDocument.fromJson(decoded);
    } on TypeError catch (e) {
      throw FormatException(
        'Import file has the wrong shape for a rules export: $e',
      );
    }

    return doc;
  }

  Future<String> preview(String filePath) async {
    final doc = await readDocument(filePath);
    final existing = await _repo.getAllRules();
    return '${doc.rules.length} imported entries. Existing managed entries are kept unchanged. '
        'Legacy intent is imported for review without writing to NVIDIA. '
        'Explicit values and restore-default intent affect every application sharing a profile. Conflicts with existing shared-profile intent are rejected.\n\n'
        '${doc.rules.map((r) => '${r.exePath}: ${existing.any((e) => normalizeWindowsPath(e.exePath) == normalizeWindowsPath(r.exePath)) ? 'keep existing' : r.intentKind.name} (${r.intendedValue.toRadixString(16)})').join('\n')}';
  }

  /// Parse [filePath] and re-apply every rule through [ApplyExclusionService].
  ///
  /// [skipMissingFiles] controls what happens when an entry's `.exe` is not
  /// currently on disk. When true (default), those entries are skipped and
  /// surfaced via [RulesImportResult.skippedMissingFile]. When false, they
  /// are fed into the NVAPI flow anyway (NVAPI accepts the write — the
  /// exclusion just won't match until the exe reappears).
  Future<RulesImportResult> importFromFile(
    String filePath, {
    bool skipMissingFiles = true,
  }) async {
    final doc = await readDocument(filePath);

    var imported = 0;
    var alreadyManaged = 0;
    var skippedMissing = 0;
    var failed = 0;
    final errors = <String>[];

    for (final entry in doc.rules) {
      // Normalise the path once, up front, so every subsequent decision
      // in the loop agrees. Without this, `_repo.getRuleByExePath`
      // could miss a match on a slash-variant of the same file while
      // `_addProgram.commit` (which normalises internally) would still
      // upsert to the canonical form — the import would then count it
      // as a fresh import even though a row already existed. See plan
      // F-13.
      final normalizedPath = p.normalize(entry.exePath);

      if (skipMissingFiles &&
          !isBareAttachment(normalizedPath) &&
          !File(normalizedPath).existsSync()) {
        skippedMissing++;
        continue;
      }

      final existing = await _repo.getRuleByExePath(normalizedPath);
      if (existing != null) {
        alreadyManaged++;
        continue;
      }
      try {
        final now = DateTime.now();
        final seed = ManagedRule(
          exePath: normalizedPath,
          exeName: entry.exeName,
          profileName: entry.profileName,
          profileWasPredefined: entry.profileWasPredefined,
          profileWasCreated: false,
          intendedValue: entry.intendedValue,
          intentKind: entry.intentKind,
          attachmentPath: entry.attachmentPath,
          createdAt: now,
          updatedAt: now,
        );
        if (entry.intentKind == RuleIntent.legacy) {
          await _repo.insertRule(seed);
          imported++;
          continue;
        }
        if (isBareAttachment(normalizedPath) &&
            (await _nvapi.findApplication(normalizedPath))?['found'] != true) {
          failed++;
          errors.add(
            '${entry.exeName}: bare attachment is not known to the driver.',
          );
          continue;
        }
        final result = await _apply.apply(
          normalizedPath,
          preFetchedExisting: seed,
          value: entry.intendedValue,
          intentKind: entry.intentKind,
          preserveSharedIntent: true,
        );
        if (!result.success) {
          failed++;
          errors.add('${entry.exeName}: ${result.errorMessage ?? "failed"}');
          continue;
        }
        imported++;
      } catch (e) {
        failed++;
        errors.add('${entry.exeName}: $e');
      }
    }

    return RulesImportResult(
      total: doc.rules.length,
      imported: imported,
      alreadyManaged: alreadyManaged,
      skippedMissingFile: skippedMissing,
      failed: failed,
      errors: errors,
    );
  }
}
