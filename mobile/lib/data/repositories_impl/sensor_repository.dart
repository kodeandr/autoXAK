/// Native batches are ingested in order, including the final stop batch.
library;

import 'dart:async';

import '../../infrastructure/native/sensor_bridge.dart';
import '../services/telemetry_buffer.dart';

class SensorRepository {
  final SensorBridge _bridge;
  final TelemetryBuffer _buffer;
  final void Function(SensorEvent event)? onEvent;
  final void Function(Object error)? onError;
  final Duration finalBatchTimeout;
  StreamSubscription<SensorEvent>? _subscription;
  Future<void> _queue = Future.value();
  Future<void>? _stopping;
  Completer<void>? _finalBatch;
  String? _sessionId;
  bool _accepting = false;

  SensorRepository({
    required SensorBridge bridge,
    required TelemetryBuffer buffer,
    this.onEvent,
    this.onError,
    this.finalBatchTimeout = const Duration(seconds: 2),
  }) : _bridge = bridge,
       _buffer = buffer;

  Future<void> startListening(String sessionId) async {
    if (_subscription != null) throw StateError('Already listening');
    _sessionId = sessionId;
    _finalBatch = Completer<void>();
    _accepting = true;
    _subscription = _bridge.sensorEventStream.listen(
      (event) {
        unawaited(
          _ingest(event).catchError((Object e) {
            onError?.call(e);
          }),
        );
      },
      onError: (Object error) {
        onError?.call(error);
      },
    );
    try {
      await _bridge.startRecording(sessionId: sessionId);
      _buffer.startFlushTimer(sessionId);
    } catch (_) {
      // Native startup can partially succeed. Drain what it emitted before
      // releasing the subscription; leave durable data available for recovery.
      try {
        await stopListening();
      } catch (_) {
        /* Retain the original error. */
      }
      rethrow;
    }
  }

  Future<void> _ingest(SensorEvent event) {
    if (!_accepting || event.sessionId != _sessionId) return Future.value();
    final operation = _queue.then((_) async {
      await _buffer.addBatch(
        _sessionId!,
        gps: event.gpsPoints,
        motion: event.motionPoints,
        telemetry: event.telemetryPoints,
      );
      onEvent?.call(event);
    });
    _queue = operation.then<void>(
      (_) {},
      onError: (Object e, StackTrace st) {},
    );
    // Complete on receipt, not after persistence: stop awaits the write queue too.
    if (event.isFinal && !_finalBatch!.isCompleted) _finalBatch!.complete();
    return operation;
  }

  /// Used by the dev-only simulator; it takes exactly the native ingestion path.
  Future<void> injectEvent(SensorEvent event) => _ingest(event);

  Future<void> stopListening() => _stopping ??= _stop().whenComplete(() {
    _stopping = null;
  });

  Future<void> _stop() async {
    final sessionId = _sessionId;
    if (sessionId == null) return;
    _buffer.stopFlushTimer();
    await _bridge.stopRecording();
    await _finalBatch!.future.timeout(finalBatchTimeout, onTimeout: () {});
    _accepting = false;
    await _queue;
    await _buffer.flush(sessionId);
    await _buffer.drained;
    await _subscription?.cancel();
    _subscription = null;
    _sessionId = null;
  }

  Future<Map<String, dynamic>> getStatus() => _bridge.getStatus();

  void dispose() {
    _buffer.stopFlushTimer();
    _accepting = false;
    unawaited(_subscription?.cancel());
    _bridge.dispose();
  }
}
