import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadowplay_toggler/widgets/startup_gate.dart';

void main() {
  const app = MaterialApp(home: Scaffold(body: Text('App ready')));

  testWidgets('first frame renders while initialization is pending', (
    tester,
  ) async {
    final startup = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(
      StartupGate(
        initialize: () {
          calls++;
          return startup.future;
        },
        child: app,
      ),
    );
    expect(find.text('Starting ShadowPlay Toggler…'), findsOneWidget);
    expect(find.text('App ready'), findsNothing);
    await tester.pump();
    expect(calls, 1);
    startup.complete();
    await tester.pumpAndSettle();
    expect(find.text('App ready'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('database startup failure renders details instead of hiding', (
    tester,
  ) async {
    final startup = Completer<void>();
    await tester.pumpWidget(
      StartupGate(initialize: () => startup.future, child: app),
    );
    startup.completeError(StateError('duplicate column name: intent_kind'));
    await tester.pumpAndSettle();
    expect(find.text('Could not start ShadowPlay Toggler'), findsOneWidget);
    expect(find.textContaining('duplicate column name'), findsOneWidget);
    expect(find.text('App ready'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('synchronous native loading failure also renders details', (
    tester,
  ) async {
    await tester.pumpWidget(
      StartupGate(
        initialize: () => throw StateError('Missing bridge DLL'),
        child: app,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Missing bridge DLL'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
