import 'package:flutter/material.dart';

import '../constants/app_theme.dart';
import '../services/log_buffer.dart';

/// Draw a first frame even when native/database initialization fails or stalls.
class StartupGate extends StatefulWidget {
  final Future<void> Function() initialize;
  final Widget child;

  const StartupGate({super.key, required this.initialize, required this.child});

  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate> {
  late final Future<void> _initialization;

  @override
  void initState() {
    super.initState();
    _initialization = Future<void>.sync(widget.initialize).catchError((
      Object error,
      StackTrace stack,
    ) {
      LogBuffer.instance.add(LogLevel.error, 'Startup failed: $error');
      LogBuffer.instance.addBlock(LogLevel.error, '$stack');
      Error.throwWithStackTrace(error, stack);
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _initialization,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.done &&
          !snapshot.hasError) {
        return widget.child;
      }
      return MaterialApp(
        title: 'ShadowPlay Toggler',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: snapshot.hasError
                      ? [
                          const Icon(Icons.error_outline, size: 36),
                          const SizedBox(height: 16),
                          const Text('Could not start ShadowPlay Toggler'),
                          const SizedBox(height: 12),
                          SelectableText('${snapshot.error}'),
                          const SizedBox(height: 12),
                          const Text(
                            'Close the app and report these details. '
                            'You do not need to delete your saved rules.',
                          ),
                        ]
                      : const [
                          CircularProgressIndicator(),
                          SizedBox(height: 16),
                          Text('Starting ShadowPlay Toggler…'),
                        ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
