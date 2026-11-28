/// v2 Recordings API client for chunks + trip lifecycle
import 'package:dio/dio.dart';
import '../../domain/models/sensor_reading.dart';

class RecordingsApiV2 {
  final Dio _dio;

  RecordingsApiV2(this._dio);

  /// PUT /api/v2/vehicle
  Future<Map<String, dynamic>> putVehicle(
    Map<String, dynamic> vehicleProfile,
  ) async {
    try {
      final response = await _dio.put(
        '/api/v2/vehicle',
        data: vehicleProfile,
      );
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  /// GET /api/v2/vehicle
  Future<Map<String, dynamic>?> getVehicle() async {
    try {
      final response = await _dio.get('/api/v2/vehicle');
      final data = response.data as Map<String, dynamic>;
      return data['vehicle'] as Map<String, dynamic>?;
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  /// POST /api/v2/trips (idempotent, creates trip session)
  Future<Map<String, dynamic>> createTrip({
    required String tripId,
    required int startedAtMs,
    required Map<String, dynamic> vehicle,
    Map<String, dynamic>? device,
  }) async {
    try {
      final response = await _dio.post(
        '/api/v2/trips',
        data: {
          'trip_id': tripId,
          'started_at_ms': startedAtMs,
          'vehicle': vehicle,
          'device': device ?? {},
        },
      );
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  /// PUT /api/v2/trips/{trip_id}/chunks/{sequence}
  Future<Map<String, dynamic>> uploadChunk({
    required String tripId,
    required int sequence,
    required List<GpsPoint> gps,
    required List<MotionPoint> motion,
  }) async {
    try {
      final response = await _dio.put(
        '/api/v2/trips/$tripId/chunks/$sequence',
        data: {
          'gps': gps.map((p) => p.toJson()).toList(),
          'motion': motion.map((p) => p.toJson()).toList(),
        },
      );
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  /// POST /api/v2/trips/{trip_id}/complete
  Future<Map<String, dynamic>> completeTrip({
    required String tripId,
    required int endedAtMs,
    required int chunkCount,
    required String endReason,
    Map<String, dynamic>? control,
  }) async {
    try {
      final response = await _dio.post(
        '/api/v2/trips/$tripId/complete',
        data: {
          'ended_at_ms': endedAtMs,
          'chunk_count': chunkCount,
          'end_reason': endReason,
          if (control != null) 'control': control,
        },
      );
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  /// GET /api/v2/trips/{trip_id} (for state inspection on 409)
  Future<Map<String, dynamic>> getTripDetails(String tripId) async {
    try {
      final response = await _dio.get('/api/v2/trips/$tripId');
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  void _handleDioError(DioException e) {
    final statusCode = e.response?.statusCode;
    final detail = e.response?.data is Map
        ? (e.response!.data as Map<String, dynamic>)['detail']
        : null;
    print('API error: $statusCode - $detail');
  }
}

/// v1 Legacy telemetry API (for session completion + balance credit)
class RecordingsApiV1 {
  final Dio _dio;

  RecordingsApiV1(this._dio);

  /// POST /api/v1/telemetry/session
  /// - Idempotent (requires session_id UUID)
  /// - Credits user balance atomically
  /// - Returns ExtendedTripCalculationResult
  Future<Map<String, dynamic>> submitSession({
    required String sessionId,
    required String userId,
    required String carId,
    required List<Map<String, dynamic>> telemetryStream,
    Map<String, dynamic>? rawRecording,
  }) async {
    try {
      final response = await _dio.post(
        '/api/v1/telemetry/session',
        data: {
          'session_id': sessionId,
          'user_id': userId,
          'car_id': carId,
          'telemetry_stream': telemetryStream,
          if (rawRecording != null) 'raw_recording': rawRecording,
        },
      );
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  /// POST /api/v1/telemetry/preview (for live estimate)
  Future<Map<String, dynamic>> previewSession({
    required String sessionId,
    required String userId,
    required String carId,
    required List<Map<String, dynamic>> telemetryStream,
    int samplingStride = 1,
  }) async {
    try {
      final response = await _dio.post(
        '/api/v1/telemetry/preview',
        data: {
          'session_id': sessionId,
          'user_id': userId,
          'car_id': carId,
          'telemetry_stream': telemetryStream,
          'sampling_stride': samplingStride,
        },
      );
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  void _handleDioError(DioException e) {
    final statusCode = e.response?.statusCode;
    final detail = e.response?.data is Map
        ? (e.response!.data as Map<String, dynamic>)['detail']
        : null;
    print('API error: $statusCode - $detail');
  }
}
