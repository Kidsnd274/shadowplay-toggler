import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/attachment_identity.dart';
import '../providers/scan_provider.dart';
import '../services/notification_service.dart';

/// Preview actual profile-wide effects, including applications outside Managed.
///
/// A fresh scan always runs first, so an unverifiable scope refuses the
/// action. With [onlyIfShared], the dialog is skipped when the affected
/// profiles contain nothing beyond the requested [paths], so a plain toggle
/// on a single-app profile stays one click, as in v1.0.1.
Future<bool> confirmProfileScope(
  BuildContext context,
  WidgetRef ref, {
  required List<String> paths,
  required String title,
  required String message,
  bool destructive = false,
  bool onlyIfShared = false,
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

  // Profile -> attached applications, as the driver reports them.
  final byProfile = <String, Set<String>>{};
  for (final s in scan.observations) {
    if (!profiles.contains(s.profileName)) continue;
    final apps = byProfile.putIfAbsent(s.profileName, () => <String>{});
    if (s.appExePath.isNotEmpty) apps.add(s.appExePath);
  }
  bool attachmentMatches(String app, String path) =>
      normalizeWindowsPath(app) == normalizeWindowsPath(path) ||
      (isBareAttachment(app) &&
          attachmentBasename(app) == attachmentBasename(path));
  bool isRequested(String app) => paths.any((p) => attachmentMatches(app, p));
  final allApps = byProfile.values.expand((apps) => apps).toSet();
  final unattached = paths
      .where((p) => !allApps.any((a) => attachmentMatches(a, p)))
      .toList();
  final otherApps = allApps.where((a) => !isRequested(a)).toSet();

  if (onlyIfShared && !destructive && otherApps.isEmpty) return true;

  return await showDialog<bool>(
        context: context,
        builder: (_) => _ProfileScopeDialog(
          title: title,
          message: message,
          destructive: destructive,
          byProfile: byProfile,
          unattached: unattached,
          otherAppCount: otherApps.length,
          isRequested: isRequested,
        ),
      ) ??
      false;
}

class _ProfileScopeDialog extends StatelessWidget {
  final String title;
  final String message;
  final bool destructive;
  final Map<String, Set<String>> byProfile;
  final List<String> unattached;
  final int otherAppCount;
  final bool Function(String app) isRequested;

  const _ProfileScopeDialog({
    required this.title,
    required this.message,
    required this.destructive,
    required this.byProfile,
    required this.unattached,
    required this.otherAppCount,
    required this.isRequested,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final profileNames = byProfile.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final profileCount = profileNames.length;

    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message, style: theme.textTheme.bodyMedium),
            if (otherAppCount > 0) ...[
              const SizedBox(height: 12),
              _SharedWarning(count: otherAppCount, profiles: profileCount),
            ],
            const SizedBox(height: 16),
            Text(
              profileCount == 0
                  ? 'Affected NVIDIA profiles'
                  : 'Affected NVIDIA profiles ($profileCount)',
              style: theme.textTheme.labelMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: 6),
            Flexible(
              child: Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.35,
                  ),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.4,
                    ),
                  ),
                ),
                constraints: const BoxConstraints(maxHeight: 260),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final name in profileNames)
                        _ProfileGroup(
                          name: name,
                          apps: byProfile[name]!.toList()
                            ..sort(
                              (a, b) =>
                                  a.toLowerCase().compareTo(b.toLowerCase()),
                            ),
                          isRequested: isRequested,
                        ),
                      if (unattached.isNotEmpty)
                        _ProfileGroup(
                          name: 'Not attached yet',
                          note: 'Attached to a profile when enabled',
                          apps: unattached,
                          isRequested: (_) => true,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.error,
                  foregroundColor: theme.colorScheme.onError,
                )
              : null,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(destructive ? 'Delete profile' : 'Apply'),
        ),
      ],
    );
  }
}

class _SharedWarning extends StatelessWidget {
  final int count;
  final int profiles;
  const _SharedWarning({required this.count, required this.profiles});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const amber = Color(0xFFFFB74D);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: amber.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded, size: 18, color: amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'NVIDIA settings apply to a whole profile. This also affects '
              '$count other application${count == 1 ? '' : 's'} attached '
              'to ${profiles == 1 ? 'the same profile' : 'these profiles'}.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileGroup extends StatelessWidget {
  final String name;
  final String? note;
  final List<String> apps;
  final bool Function(String app) isRequested;

  const _ProfileGroup({
    required this.name,
    required this.apps,
    required this.isRequested,
    this.note,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (note != null)
            Text(
              note!,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          if (apps.isEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 2),
              child: Text(
                'No applications attached',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
          for (final app in apps)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    isRequested(app)
                        ? Icons.check_circle_outline
                        : Icons.subdirectory_arrow_right,
                    size: 14,
                    color: isRequested(app)
                        ? theme.colorScheme.primary
                        : const Color(0xFFFFB74D),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SelectableText(
                      app,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isRequested(app) ? null : muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
