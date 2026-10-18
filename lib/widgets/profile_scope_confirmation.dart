import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/attachment_identity.dart';
import '../providers/scan_provider.dart';
import '../services/notification_service.dart';
import 'confirmation_dialog.dart';

/// Preview actual profile-wide effects, including applications outside Managed.
Future<bool> confirmProfileScope(
  BuildContext context,
  WidgetRef ref, {
  required List<String> paths,
  required String title,
  required String message,
  bool destructive = false,
}) async {
  final scan = await ref.read(scanServiceProvider).scanProfiles();
  if (!context.mounted) return false;
  if (!scan.complete || scan.hasError) {
    NotificationService.showError(
      'Cannot verify affected profiles. Refresh and retry.',
      details: scan.error ?? scan.warnings.join('\n'),
    );
    return false;
  }
  final profiles = <String>{};
  for (final path in paths) {
    final managed = scan.managedObservations[path];
    if (managed != null) {
      profiles.add(managed.profileName);
      continue;
    }
    final matches = scan.observations.where(
      (s) =>
          normalizeWindowsPath(s.appExePath) == normalizeWindowsPath(path) ||
          (isBareAttachment(s.appExePath) &&
              attachmentBasename(s.appExePath) == attachmentBasename(path)),
    );
    profiles.addAll(matches.map((s) => s.profileName));
    if (matches.isEmpty) {
      // Native create-or-reuse may find an existing profile named after the exe.
      profiles.addAll(
        scan.observations
            .where(
              (s) => s.profileName.toLowerCase() == attachmentBasename(path),
            )
            .map((s) => s.profileName),
      );
    }
  }
  final scope =
      scan.observations
          .where((s) => profiles.contains(s.profileName))
          .map(
            (s) =>
                '${s.profileName}: ${s.appExePath.isEmpty ? '(no applications)' : s.appExePath}',
          )
          .toSet()
          .toList()
        ..sort();
  return ConfirmationDialog.show(
    context,
    title: title,
    destructive: destructive,
    message:
        '$message\n\nRequested entries (${paths.length}):\n${paths.join('\n')}\n\n'
        'All applications on affected profiles (${profiles.length}):\n'
        '${scope.isEmpty ? 'Missing attachments will be created when enabling.' : scope.join('\n')}',
    confirmLabel: destructive ? 'Delete profile' : 'Apply',
  );
}
