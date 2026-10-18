import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadowplay_toggler/native/bridge_ffi.dart';
import 'package:shadowplay_toggler/services/bridge_gateway.dart';
import 'package:shadowplay_toggler/services/nvapi_service.dart';

class TransactionBridge extends Fake implements BridgeFfi {
  int persisted = 0;
  int staged = 0;
  bool failSave = true;
  bool failRecovery = false;
  bool destroyed = false;
  final events = <String>[];
  @override
  int Function() get isInitialized =>
      () => destroyed ? 0 : 1;
  @override
  int Function() get loadSettings => () {
    events.add('load');
    if (failRecovery && events.contains('write')) return -1;
    staged = persisted;
    return 0;
  };
  @override
  int Function() get destroySession => () {
    destroyed = true;
    events.add('destroy');
    return 0;
  };
  @override
  String getErrorMessage(int status) => 'injected failure';
  @override
  String? applyExclusion(String path) {
    events.add('write');
    staged = 0x10000000;
    if (failSave) return jsonEncode({'success': false, 'error': 'save failed'});
    persisted = staged;
    return jsonEncode({'success': true});
  }

  @override
  String? clearExclusion(String path) {
    events.add('clear');
    persisted =
        staged; // A later save would leak staged work unless reload happened.
    return jsonEncode({'success': true});
  }
}

void main() {
  test(
    'failed save is reloaded before a later transaction can commit',
    () async {
      final bridge = TransactionBridge();
      final service = NvapiService(BridgeGateway(bridge));
      final failure = await service.applyExclusion('a.exe');
      expect(failure?['success'], isFalse);
      expect(failure?['error'], contains('uncertain'));
      expect(bridge.staged, 0);
      await service.clearExclusion('b.exe');
      expect(bridge.persisted, 0);
      expect(bridge.events, ['load', 'write', 'load', 'load', 'clear', 'load']);
    },
  );
  test(
    'failed recovery destroys the dirty session and reports uncertain outcome',
    () async {
      final bridge = TransactionBridge()..failRecovery = true;
      final service = NvapiService(BridgeGateway(bridge));
      await expectLater(
        service.applyExclusion('a.exe'),
        throwsA(
          isA<NvapiNativeException>().having(
            (e) => e.message,
            'message',
            contains('uncertain'),
          ),
        ),
      );
      expect(bridge.destroyed, isTrue);
      await expectLater(
        service.clearExclusion('b.exe'),
        throwsA(isA<NvapiNativeException>()),
      );
    },
  );
  test(
    'complete mutation boundaries stay serialized for concurrent requests',
    () async {
      final bridge = TransactionBridge()..failSave = false;
      final service = NvapiService(BridgeGateway(bridge));
      await Future.wait([
        service.applyExclusion('a.exe'),
        service.clearExclusion('b.exe'),
      ]);
      expect(bridge.events, ['load', 'write', 'load', 'load', 'clear', 'load']);
    },
  );
}
