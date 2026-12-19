/// Serialized immutable SQLite chunks; failed writes retain every point.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' show min, max;

import '../../domain/models/sensor_reading.dart';
import '../datasources/local/app_database.dart';

class TelemetryBuffer {
  static const int maxPointsPerChunk = 500;
  static const int flushIntervalMs = 10000;
  static const int flushOnPointCount = 500;

  final AppDatabase _db;
  final String userId;
  final void Function(Object error)? onError;
  final List<TelemetryPoint> _telemetry = [];
  final List<GpsPoint> _gps = [];
  final List<MotionPoint> _motion = [];
  Future<void> _queue = Future.value();
  Timer? _flushTimer;
  String? _sessionId;
  int _nextSequence;

  TelemetryBuffer(
    this._db, {
    required this.userId,
    int initialSequence = 0,
    this.onError,
  }) : _nextSequence = initialSequence {
    if (initialSequence < 0) throw ArgumentError.value(initialSequence);
  }

  Future<void> _serialize(Future<void> Function() action) {
    final operation = _queue.then((_) => action());
    // Keep the queue usable after failure; the caller still receives the error.
    _queue = operation.then<void>(
      (_) {},
      onError: (Object e, StackTrace st) {},
    );
    return operation;
  }

  void _bind(String sessionId) {
    _sessionId ??= sessionId;
    if (_sessionId != sessionId) {
      throw StateError('Buffer belongs to another trip');
    }
  }

  Future<void> addBatch(
    String sessionId, {
    List<GpsPoint> gps = const [],
    List<MotionPoint> motion = const [],
    List<TelemetryPoint> telemetry = const [],
  }) => _serialize(() async {
    _bind(sessionId);
    // Append before writing so any failing write leaves this entire batch owned
    // by the buffer. Flush slices are bounded even for oversized native batches.
    _gps.addAll(gps);
    _motion.addAll(motion);
    _telemetry.addAll(telemetry);
    while (_totalPoints >= maxPointsPerChunk) {
      await _flushChunk(sessionId);
    }
  });

  Future<void> addMotionPoint(String sessionId, MotionPoint point) =>
      addBatch(sessionId, motion: [point]);
  Future<void> addGpsPoint(String sessionId, GpsPoint point) =>
      addBatch(sessionId, gps: [point]);
  Future<void> addTelemetryPoint(String sessionId, TelemetryPoint point) =>
      addBatch(sessionId, telemetry: [point]);

  int get _totalPoints => _gps.length + _motion.length + _telemetry.length;

  Future<void> flush(String sessionId) => _serialize(() async {
    _bind(sessionId);
    while (_totalPoints > 0) {
      await _flushChunk(sessionId);
    }
  });

  Future<void> _flushChunk(String sessionId) async {
    final gps = _gps.take(maxPointsPerChunk).toList();
    final motion = _motion.take(maxPointsPerChunk - gps.length).toList();
    final telemetry = _telemetry
        .take(maxPointsPerChunk - gps.length - motion.length)
        .toList();
    final active = await _db.getActiveTrip(sessionId, userId: userId);
    if (active == null) throw StateError('Active trip not found for owner');
    final timestamps = [
      ...gps.map((p) => p.timestampMs),
      ...motion.map((p) => p.timestampMs),
      ...telemetry.map((p) => active.startedAtMs + (p.t * 1000).round()),
    ];
    await _db.insertChunk(
      ActiveTripChunkRow(
        sessionId: sessionId,
        sequence: _nextSequence,
        telemetryStream: jsonEncode(telemetry.map((p) => p.toJson()).toList()),
        gpsSamples: jsonEncode(gps.map((p) => p.toJson()).toList()),
        motionSamples: jsonEncode(motion.map((p) => p.toJson()).toList()),
        minTimestampMs: timestamps.reduce(min),
        maxTimestampMs: timestamps.reduce(max),
        pointCount: timestamps.length,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
      userId: userId,
    );
    _nextSequence++;
    _gps.removeRange(0, gps.length);
    _motion.removeRange(0, motion.length);
    _telemetry.removeRange(0, telemetry.length);
  }

  void startFlushTimer(String sessionId) {
    stopFlushTimer();
    _flushTimer = Timer.periodic(
      const Duration(milliseconds: flushIntervalMs),
      (_) {
        unawaited(
          flush(sessionId).catchError((Object e) {
            onError?.call(e);
          }),
        );
      },
    );
  }

  void stopFlushTimer() {
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  Future<void> get drained => _queue;
  int get pendingGpsCount => _gps.length;
  int get pendingMotionCount => _motion.length;
  int get pendingTelemetryCount => _telemetry.length;
  int get nextSequence => _nextSequence;
  List<GpsPoint> get gpsBufferSnapshot => List.unmodifiable(_gps);
  List<MotionPoint> get motionBufferSnapshot => List.unmodifiable(_motion);
}
