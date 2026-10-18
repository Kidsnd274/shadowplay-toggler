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

/// Snackbar-styled notice that participates in layout instead of floating
/// over it, so it can never obscure a list row (plan B01). Mounted at the
/// bottom of the app shell, where v1.0.1's floating snackbars appeared.
class NotificationArea extends StatelessWidget {
  const NotificationArea({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppNotice?>(
    valueListenable: NotificationService.current,
    builder: (context, notice, _) {
      return AnimatedSize(
        duration: const Duration(milliseconds: 150),
        alignment: Alignment.bottomCenter,
        child: notice == null
            ? const SizedBox(width: double.infinity)
            : _NoticeCard(notice: notice),
      );
    },
  );
}

class _NoticeCard extends StatelessWidget {
  final AppNotice notice;
  const _NoticeCard({required this.notice});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (bg, fg, icon) = AppSnackbar.paletteFor(theme, notice.severity);
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: fg,
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
    );
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.3,
          ),
          child: Material(
            color: bg,
            elevation: 2,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
              child: Row(
                children: [
                  Icon(icon, color: fg, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          notice.message,
                          style: TextStyle(color: fg, fontSize: 13),
                        ),
                      ),
                    ),
                  ),
                  if (notice.onAction != null)
                    TextButton(
                      style: buttonStyle,
                      onPressed: notice.onAction,
                      child: Text(notice.actionLabel ?? 'Details'),
                    ),
                  // No tooltip: this sits above the Navigator, so there is
                  // no Overlay to show one in.
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    color: fg,
                    onPressed: NotificationService.dismiss,
                    icon: const Icon(Icons.close, semanticLabel: 'Dismiss'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
