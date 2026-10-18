import 'dart:async';

import 'package:flutter/material.dart';

import '../models/app_exception.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/error_dialog.dart';

/// Queued, dismissible notifications rendered in measured application layout.
/// Error details use the application's navigator overlay context.
class NotificationService {
  NotificationService._();

  /// Global messenger key installed on [MaterialApp]. Callers should use
  /// the top-level helpers below; this field is exposed mostly so the app
  /// shell can hook the key into `MaterialApp.scaffoldMessengerKey`.
  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  static final navigatorKey = GlobalKey<NavigatorState>();
  static final current = ValueNotifier<AppNotice?>(null);
  static final List<AppNotice> _queue = [];
  static Timer? _timer;

  static void dismiss() {
    _timer?.cancel();
    current.value = _queue.isEmpty ? null : _queue.removeAt(0);
    _armTimer();
  }

  static void _armTimer() {
    _timer?.cancel();
    final notice = current.value;
    if (notice == null ||
        notice.onAction != null ||
        notice.severity == AppNotificationSeverity.error) {
      return;
    }
    _timer = Timer(const Duration(seconds: 6), dismiss);
  }

  static BuildContext? _context(BuildContext? context) {
    final overlay = navigatorKey.currentState?.overlay;
    if (overlay != null && overlay.context.mounted) return overlay.context;
    return context;
  }

  static void _show(
    BuildContext? context, {
    required String message,
    required AppNotificationSeverity severity,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final notice = AppNotice(message, severity, actionLabel, onAction);
    if (current.value == null) {
      current.value = notice;
      _armTimer();
    } else {
      _queue.add(notice);
    }
  }

  static void showSuccess(String message, {BuildContext? context}) {
    _show(context, message: message, severity: AppNotificationSeverity.success);
  }

  static void showError(
    String message, {
    BuildContext? context,
    String? details,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    _show(
      context,
      message: message,
      severity: AppNotificationSeverity.error,
      actionLabel: actionLabel ?? (details != null ? 'Details' : null),
      onAction:
          onAction ??
          (details != null
              ? () {
                  final ctx = _context(context);
                  if (ctx == null) return;
                  ErrorDialog.show(
                    ctx,
                    title: 'Error details',
                    message: message,
                    technicalDetails: details,
                  );
                }
              : null),
    );
  }

  static void showWarning(String message, {BuildContext? context}) {
    _show(context, message: message, severity: AppNotificationSeverity.warning);
  }

  static void showInfo(
    String message, {
    BuildContext? context,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    _show(
      context,
      message: message,
      severity: AppNotificationSeverity.info,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// Convenience: show a short info toast telling the user to restart the
  /// target executable so the capture-exclusion change takes effect.
  static void showRestartTargetHint(String exeName, {BuildContext? context}) {
    final previous = _queue.isNotEmpty ? _queue.removeLast() : current.value;
    final message = 'Restart $exeName for changes to take effect.';
    if (previous != null &&
        previous.severity == AppNotificationSeverity.success) {
      final combined = AppNotice(
        '${previous.message} $message',
        previous.severity,
        previous.actionLabel,
        previous.onAction,
      );
      if (_queue.isEmpty && identical(current.value, previous)) {
        current.value = combined;
        _armTimer();
      } else {
        _queue.add(combined);
      }
    } else {
      if (previous != null && !identical(previous, current.value)) {
        _queue.add(previous);
      }
      showInfo(message, context: context);
    }
  }

  /// Show a user-friendly error message sourced from an [AppException].
  /// Prefers the snackbar path unless [asDialog] is true.
  static Future<void> reportException(
    AppException error, {
    BuildContext? context,
    bool asDialog = false,
    String? title,
  }) async {
    if (asDialog) {
      final ctx = _context(context);
      if (ctx == null) return;
      await ErrorDialog.showForException(ctx, error, title: title);
      return;
    }
    showError(error.message, context: context, details: error.technicalDetails);
  }
}

class AppNotice {
  final String message;
  final AppNotificationSeverity severity;
  final String? actionLabel;
  final VoidCallback? onAction;
  const AppNotice(this.message, this.severity, this.actionLabel, this.onAction);
}

/// The notification participates in layout, so it cannot obscure a list row.
class NotificationArea extends StatelessWidget {
  const NotificationArea({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppNotice?>(
    valueListenable: NotificationService.current,
    builder: (context, notice, _) {
      if (notice == null) return const SizedBox.shrink();
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.3,
        ),
        child: SingleChildScrollView(
          child: MaterialBanner(
            content: Semantics(liveRegion: true, child: Text(notice.message)),
            backgroundColor: notice.severity == AppNotificationSeverity.error
                ? Theme.of(context).colorScheme.errorContainer
                : Theme.of(context).colorScheme.surfaceContainerHighest,
            actions: [
              if (notice.onAction != null)
                TextButton(
                  onPressed: notice.onAction,
                  child: Text(notice.actionLabel ?? 'Details'),
                ),
              TextButton(
                onPressed: NotificationService.dismiss,
                child: const Text('Dismiss'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
