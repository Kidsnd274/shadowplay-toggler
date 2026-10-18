import 'dart:async';
import '../services/bridge_gateway.dart';
import 'nvapi_service_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/nvapi_state.dart';
import '../native/bridge_ffi.dart';

class NvapiNotifier extends StateNotifier<NvapiState> {
  final BridgeGateway _gateway;
  NvapiNotifier(this._gateway) : super(const NvapiUninitialized());

  Future<void> initialize() async {
    if (state is NvapiInitializing || state is NvapiReady) return;
    state = const NvapiInitializing();
    try {
      final result = await _gateway.runExclusive((bridge) {
        final initialized = bridge.initialize();
        if (initialized != 0) {
          return NvapiError('NVAPI initialization failed: $initialized');
        }
        final opened = bridge.openSession();
        if (opened != 0) {
          return NvapiError(
            'DRS session failed: ${bridge.getErrorMessage(opened)}',
          );
        }
        return const NvapiReady();
      });
      if (mounted) state = result;
    } catch (e) {
      if (mounted) state = NvapiError('Bridge error: $e');
    }
  }

  Future<void> shutdown() async {
    await _gateway.runExclusive((bridge) {
      bridge.destroySession();
      bridge.shutdown();
    });
    if (mounted) state = const NvapiUninitialized();
  }

  @override
  void dispose() {
    unawaited(shutdown());
    super.dispose();
  }
}

final bridgeFfiProvider = Provider<BridgeFfi>((ref) => BridgeFfi());

final nvapiProvider = StateNotifierProvider<NvapiNotifier, NvapiState>(
  (ref) => NvapiNotifier(ref.read(bridgeGatewayProvider)),
);
