/// Dart sensor bridge for native platform channel communication
/// Receives sensor data from Android/iOS and emits typed events
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../../domain/models/sensor_reading.dart';

class SensorBridge {
  static const methodChannel = MethodChannel('com.autoxak.mobile/sensors');
  static const eventChannel = EventChannel('com.autoxak.mobile/sensor_events');

  late Stream<dynamic> _eventStream;
  StreamSubscription<dynamic>? _subscription;

  /// Start recording: activates IMU + GPS
  Future<void> startRecording() async {
    try {
      await methodChannel.invokeMethod('startRecording');
    } catch (e) {
      print('Error starting recording: $e');
      rethrow;
    }
  }

  /// Stop recording: deactivates sensors
  Future<void> stopRecording() async {
    try {
      await methodChannel.invokeMethod('stopRecording');
    } catch (e) {
      print('Error stopping recording: $e');
      rethrow;
    }
  }

  /// Get current recording status
  Future<Map<String, dynamic>> getStatus() async {
    try {
      final result = await methodChannel.invokeMethod('getStatus');
      return Map<String, dynamic>.from(result);
    } catch (e) {
      print('Error getting status: $e');
      rethrow;
    }
  }

  /// Check if device allows battery optimization exceptions
  Future<bool> canRequestBatteryOptimizationException() async {
    try {
      final result =
          await methodChannel.invokeMethod('canRequestBatteryOptimizationException');
      return result as bool;
    } catch (e) {
      print('Error checking battery optimization: $e');
      return false;
    }
  }

  /// Listen to sensor events stream
  /// Emits batched GPS + motion events
  Stream<SensorEvent> get sensorEventStream {
    _eventStream = eventChannel.receiveBroadcastStream();
    return _eventStream.map((event) {
      return SensorEvent.fromMap(event);
    }).cast<SensorEvent>();
  }

  /// Dispose resources
  void dispose() {
    _subscription?.cancel();
  }
}

/// Batched sensor event (GPS + motion + telemetry)
class SensorEvent {
  final List<GpsPoint> gpsPoints;
  final List<MotionPoint> motionPoints;
  final List<TelemetryPoint> telemetryPoints;
  final int batchTimestampMs;

  SensorEvent({
    required this.gpsPoints,
    required this.motionPoints,
    required this.telemetryPoints,
    required this.batchTimestampMs,
  });

  factory SensorEvent.fromMap(dynamic data) {
    final map = Map<String, dynamic>.from(data);
    final gpsData = List<Map<String, dynamic>>.from(map['gps'] ?? []);
    final motionData = List<Map<String, dynamic>>.from(map['motion'] ?? []);
    final telemetryData = List<Map<String, dynamic>>.from(map['telemetry'] ?? []);

    return SensorEvent(
      gpsPoints: gpsData
          .map((p) => GpsPoint.fromJson(Map<String, dynamic>.from(p)))
          .toList(),
      motionPoints: motionData
          .map((p) => MotionPoint.fromJson(Map<String, dynamic>.from(p)))
          .toList(),
      telemetryPoints: telemetryData
          .map((p) => TelemetryPoint.fromJson(Map<String, dynamic>.from(p)))
          .toList(),
      batchTimestampMs: map['batchTimestampMs'] as int,
    );
  }

  Map<String, dynamic> toMap() => {
        'gps': gpsPoints.map((p) => p.toJson()).toList(),
        'motion': motionPoints.map((p) => p.toJson()).toList(),
        'telemetry': telemetryPoints.map((p) => p.toJson()).toList(),
        'batchTimestampMs': batchTimestampMs,
      };
}
