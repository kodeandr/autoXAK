/// v2 Recordings API + v1 Legacy telemetry API client
library;

import 'package:dio/dio.dart';

// ─────────────────────────────────────────────────────────────────
// v2 — Recordings API (chunked, durable)
// ─────────────────────────────────────────────────────────────────

class RecordingsApiV2 {
  final Dio _dio;
  RecordingsApiV2(this._dio);

  /// PUT /api/v2/vehicle
  Future<Map<String, dynamic>> putVehicle(Map<String, dynamic> profile) async {
    final r = await _dio.put('/api/v2/vehicle', data: profile);
    return r.data as Map<String, dynamic>;
  }

  /// GET /api/v2/vehicle
  Future<Map<String, dynamic>?> getVehicle() async {
    final r = await _dio.get('/api/v2/vehicle');
    final data = r.data as Map<String, dynamic>;
    return data['vehicle'] as Map<String, dynamic>?;
  }

  /// POST /api/v2/trips (idempotent — creates trip session)
  Future<Map<String, dynamic>> createTrip({
    required String tripId,
    required int startedAtMs,
    required Map<String, dynamic> vehicle,
    Map<String, dynamic>? device,
  }) async {
    final r = await _dio.post('/api/v2/trips', data: {
      'trip_id': tripId,
      'started_at_ms': startedAtMs,
      'vehicle': vehicle,
      'device': device ?? {},
    });
    return r.data as Map<String, dynamic>;
  }

  /// PUT /api/v2/trips/{trip_id}/chunks/{sequence}
  ///
  /// [payload] must be a sanitized `TripChunk` body (`gps` + `motion` lists,
  /// 1..1000 points total) as produced by `ChunkStreamBuilder.wireChunkPayload`.
  Future<Map<String, dynamic>> uploadChunk({
    required String tripId,
    required int sequence,
    required Map<String, dynamic> payload,
  }) async {
    final r = await _dio.put(
      '/api/v2/trips/$tripId/chunks/$sequence',
      data: payload,
    );
    return r.data as Map<String, dynamic>;
  }

  /// POST /api/v2/trips/{trip_id}/complete
  Future<Map<String, dynamic>> completeTrip({
    required String tripId,
    required int endedAtMs,
    required int chunkCount,
    required String endReason,
    Map<String, dynamic>? control,
  }) async {
    final r = await _dio.post('/api/v2/trips/$tripId/complete', data: {
      'ended_at_ms': endedAtMs,
      'chunk_count': chunkCount,
      'end_reason': endReason,
      if (control != null) 'control': control,
    });
    return r.data as Map<String, dynamic>;
  }

  /// GET /api/v2/trips/{trip_id} — inspect server state (used on 409)
  Future<Map<String, dynamic>> getTripDetails(String tripId) async {
    final r = await _dio.get('/api/v2/trips/$tripId');
    return r.data as Map<String, dynamic>;
  }
}

// ─────────────────────────────────────────────────────────────────
// v1 — Legacy telemetry API (DSP pipeline + balance credit)
// ─────────────────────────────────────────────────────────────────

class RecordingsApiV1 {
  final Dio _dio;
  RecordingsApiV1(this._dio);

  /// POST /api/v1/telemetry/session
  /// - Idempotent (requires RFC4122 UUID session_id)
  /// - Credits user balance atomically
  /// - Returns ExtendedTripCalculationResult
  ///
  /// [rawRecording] is required by the backend for sessions with fewer than
  /// 50 telemetry points. [boardComputerConsumptionL100Km] is optional.
  Future<Map<String, dynamic>> submitSession({
    required String sessionId,
    required String userId,
    required String carId,
    required List<Map<String, dynamic>> telemetryStream,
    Map<String, dynamic>? rawRecording,
    double? boardComputerConsumptionL100Km,
  }) async {
    final r = await _dio.post('/api/v1/telemetry/session', data: {
      'session_id': sessionId,
      'user_id': userId,
      'car_id': carId,
      'telemetry_stream': telemetryStream,
      if (rawRecording != null) 'raw_recording': rawRecording,
      if (boardComputerConsumptionL100Km != null)
        'board_computer_consumption_l100km': boardComputerConsumptionL100Km,
    });
    return r.data as Map<String, dynamic>;
  }

  /// POST /api/v1/telemetry/preview (live estimate, non-crediting)
  Future<Map<String, dynamic>> previewSession({
    required String sessionId,
    required String userId,
    required String carId,
    required List<Map<String, dynamic>> telemetryStream,
    int samplingStride = 1,
  }) async {
    final r = await _dio.post('/api/v1/telemetry/preview', data: {
      'session_id': sessionId,
      'user_id': userId,
      'car_id': carId,
      'telemetry_stream': telemetryStream,
      'sampling_stride': samplingStride,
    });
    return r.data as Map<String, dynamic>;
  }
}
