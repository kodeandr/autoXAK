/// Bounded in-memory telemetry buffer with periodic SQLite flush
/// Zero write amplification: each flush = ONE immutable INSERT
import 'dart:async';
import 'dart:convert';
import 'dart:math' show min, max;
import 'package:crypto/crypto.dart';

import '../../domain/models/sensor_reading.dart';
import '../datasources/local/app_database.dart';
import 'chunk_builder.dart';

class TelemetryBuffer {
  static const int maxPointsPerChunk = 500;
  static const int flushIntervalMs = 10000; // 10 seconds
  static const int flushOnPointCount = 500;

  final AppDatabase _db;

  final List<TelemetryPoint> _telemetryBuffer = [];
  final List<GpsPoint> _gpsBuffer = [];
  final List<MotionPoint> _motionBuffer = [];

  Timer? _flushTimer;
  int _nextSequence = 0;

  TelemetryBuffer(this._db);

  Future<void> addMotionPoint(String sessionId, MotionPoint point) async {
    _motionBuffer.add(point);
    if (_totalPoints >= flushOnPointCount) {
      await flush(sessionId);
    }
  }

  Future<void> addGpsPoint(String sessionId, GpsPoint point) async {
    _gpsBuffer.add(point);
    if (_totalPoints >= flushOnPointCount) {
      await flush(sessionId);
    }
  }

  Future<void> addTelemetryPoint(
      String sessionId, TelemetryPoint point) async {
    _telemetryBuffer.add(point);
  }

  int get _totalPoints => _gpsBuffer.length + _motionBuffer.length;

  /// Flush current buffers to SQLite immutable chunk
  Future<void> flush(String sessionId) async {
    if (_gpsBuffer.isEmpty && _motionBuffer.isEmpty) return;

    final gps = List<GpsPoint>.from(_gpsBuffer);
    final motion = List<MotionPoint>.from(_motionBuffer);
    final telemetry = List<TelemetryPoint>.from(_telemetryBuffer);

    final allTimestamps = [
      ...gps.map((p) => p.timestampMs),
      ...motion.map((p) => p.timestampMs),
    ];

    final minTs = allTimestamps.reduce(min);
    final maxTs = allTimestamps.reduce(max);
    final now = DateTime.now().millisecondsSinceEpoch;

    final chunk = ActiveTripChunkRow(
      sessionId: sessionId,
      sequence: _nextSequence++,
      telemetryStream: jsonEncode(telemetry.map((p) => p.toJson()).toList()),
      gpsSamples: jsonEncode(gps.map((p) => p.toJson()).toList()),
      motionSamples: jsonEncode(motion.map((p) => p.toJson()).toList()),
      minTimestampMs: minTs,
      maxTimestampMs: maxTs,
      pointCount: gps.length + motion.length,
      createdAt: now,
    );

    await _db.insertChunk(chunk);

    // Update active_trip last checkpoint
    await (_db.update(_db.activeTrip)
          ..where((t) => t.sessionId.equals(sessionId)))
        .write(ActiveTripCompanion(
          lastCheckpointMs: Value(now),
          accumulatedActiveMs: Value(now), // updated externally if needed
        ));

    // Clear ALL buffers (critical for RAM bounds)
    _telemetryBuffer.clear();
    _gpsBuffer.clear();
    _motionBuffer.clear();
  }

  /// Start periodic flush timer
  void startFlushTimer(String sessionId) {
    _flushTimer?.cancel();
    _flushTimer = Timer.periodic(
      const Duration(milliseconds: flushIntervalMs),
      (_) => flush(sessionId),
    );
  }

  /// Stop the flush timer
  void stopFlushTimer() {
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  /// Reset sequence counter (for new trips)
  void resetSequence() {
    _nextSequence = 0;
  }

  /// Get current in-memory point count
  int get pendingGpsCount => _gpsBuffer.length;
  int get pendingMotionCount => _motionBuffer.length;
  int get pendingTelemetryCount => _telemetryBuffer.length;

  /// Get the current next sequence number (for resuming a trip)
  int get nextSequence => _nextSequence;

  /// Set sequence counter (for crash recovery)
  void setNextSequence(int sequence) {
    _nextSequence = sequence;
  }

  /// Get a copy of current gps buffer (for final flush)
  List<GpsPoint> get gpsBufferSnapshot => List.unmodifiable(_gpsBuffer);

  /// Get a copy of current motion buffer (for final flush)
  List<MotionPoint> get motionBufferSnapshot =>
      List.unmodifiable(_motionBuffer);
}
