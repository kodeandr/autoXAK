/// Sensor repository: bridges native sensor events to domain models
/// and writes to in-memory buffers with SQLite flush
library;

import 'dart:async';

import '../datasources/local/app_database.dart';
import '../../infrastructure/native/sensor_bridge.dart';
import '../services/telemetry_buffer.dart';

class SensorRepository {
  final SensorBridge _bridge;
  // ignore: unused_field
  final AppDatabase _db; // reserved for live trip checkpoint updates (M3)
  final TelemetryBuffer _buffer;

  StreamSubscription<SensorEvent>? _subscription;

  SensorRepository({
    required SensorBridge bridge,
    required AppDatabase db,
    required TelemetryBuffer buffer,
  })  : _bridge = bridge,
        _db = db,
        _buffer = buffer;

  /// Start listening to native sensor stream and feeding the buffer
  Future<void> startListening(String sessionId) async {
    await _bridge.startRecording(sessionId: sessionId);
    _subscription = _bridge.sensorEventStream.listen(
      (event) => _handleEvent(sessionId, event),
      onError: (e) => print('Sensor stream error: $e'),
      cancelOnError: false,
    );
  }

  /// Stop listening to native sensor events
  Future<void> stopListening() async {
    await _subscription?.cancel();
    _subscription = null;
    await _bridge.stopRecording();
  }

  Future<void> _handleEvent(String sessionId, SensorEvent event) async {
    for (final p in event.motionPoints) {
      await _buffer.addMotionPoint(sessionId, p);
    }
    for (final p in event.gpsPoints) {
      await _buffer.addGpsPoint(sessionId, p);
    }
    for (final p in event.telemetryPoints) {
      await _buffer.addTelemetryPoint(sessionId, p);
    }
  }

  /// Get current recording status from native layer
  Future<Map<String, dynamic>> getStatus() => _bridge.getStatus();

  void dispose() {
    _subscription?.cancel();
    _bridge.dispose();
  }
}
