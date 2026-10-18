import 'package:flutter/material.dart';
import 'constants/app_constants.dart';
import 'constants/app_theme.dart';
import 'screens/home_screen.dart';
import 'services/notification_service.dart';
import 'widgets/error_boundary.dart';

class ShadowPlayTogglerApp extends StatelessWidget {
  const ShadowPlayTogglerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConstants.appTitle,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.dark,
      navigatorKey: NotificationService.navigatorKey,
      scaffoldMessengerKey: NotificationService.messengerKey,
      builder: (context, child) {
        return ErrorBoundary(
          child: Column(
            children: [
              const NotificationArea(),
              Expanded(child: child ?? const SizedBox.shrink()),
            ],
          ),
        );
      },
      home: const HomeScreen(),
    );
  }
}
