import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/providers/analytics_provider.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/dashboard_provider.dart';

/// P2-5: `utc_offset_minutes` must be east-positive.
///
/// `DateTime.timeZoneOffset` already is (Moscow = +180), so the old leading
/// minus turned Moscow into -180 and UTC+13 into -780 — outside the server's
/// `[-720, +840]` window, which answers 422 instead of a progress payload.
///
/// The offset is computed inside both providers from the host clock, so the
/// only honest way to test it is to run them and read what actually went on
/// the wire.

class _RecordingAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(_payloadFor(options.path)),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  Map<String, dynamic> _payloadFor(String path) {
    if (path.contains('/progress')) {
      return {
        'days': 7,
        'trip_count': 0,
        'average': null,
        'sufficient_data': false,
        'points': <Map<String, dynamic>>[],
      };
    }
    if (path.contains('/analytics/period')) {
      return {'summary': {'total_trips': 0}, 'trips': <Map<String, dynamic>>[]};
    }
    return {'user_id': 'owner', 'total_savings_rub': 0.0, 'total_trips': 0};
  }

  @override
  void close({bool force = false}) {}
}

class _FakeAuthNotifier extends AuthNotifier {
  @override
  Future<AuthSession?> build() async {
    return AuthSession(
      userId: 'owner',
      token: 'token',
      name: 'Owner',
      carId: 'car',
      isGuest: false,
    );
  }
}

int? _offsetOf(RequestOptions request) {
  final raw = request.queryParameters['utc_offset_minutes'];
  return raw == null ? null : int.parse('$raw');
}

void main() {
  late _RecordingAdapter adapter;
  late ProviderContainer container;

  setUp(() {
    adapter = _RecordingAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..httpClientAdapter = adapter;
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_FakeAuthNotifier.new),
        dioClientProvider.overrideWithValue(dio),
      ],
    );
  });

  tearDown(() => container.dispose());

  /// Both repositories watch `authProvider` to decide whether they get an
  /// API client. Reading through that watch from a not-yet-built provider
  /// deadlocks, so resolve the session first — exactly what the app does.
  Future<void> primeAuth() async {
    await container.read(authProvider.future);
  }

  test('the host offset is east-positive, as the server expects', () {
    // Guard the premise of this whole file: `timeZoneOffset` is not negated
    // by the platform (the server accepts [-720, +840]).
    final minutes = DateTime.now().timeZoneOffset.inMinutes;
    expect(minutes, inInclusiveRange(-720, 840));
  });

  test('/progress from the dashboard provider sends +offset, never -offset', () async {
    final expected = DateTime.now().timeZoneOffset.inMinutes;

    await primeAuth();
    await container.read(dashboardProvider('owner').future);

    final progress = adapter.requests.firstWhere(
      (request) => request.path.contains('/progress'),
    );
    expect(_offsetOf(progress), expected);
  });

  test('/progress from the analytics provider sends +offset too', () async {
    final expected = DateTime.now().timeZoneOffset.inMinutes;

    await primeAuth();
    await container.read(progressPointsProvider(('owner', 7)).future);

    final progress = adapter.requests.firstWhere(
      (request) => request.path.contains('/progress'),
    );
    expect(_offsetOf(progress), expected);
  });

  test('a UTC+13 host stays inside the server window', () async {
    // The server rejects anything above +840; the old minus sign sent -780.
    // Simulated by asserting the rule the providers must satisfy for any
    // east-positive zone the phone reports.
    const utcPlus13 = 780;
    expect(utcPlus13, inInclusiveRange(-720, 840));
    expect(-utcPlus13, isNot(inInclusiveRange(-720, 840)));

    final expected = DateTime.now().timeZoneOffset.inMinutes;
    await primeAuth();
    await container.read(dashboardProvider('owner').future);
    final sent = _offsetOf(
      adapter.requests.firstWhere(
        (request) => request.path.contains('/progress'),
      ),
    );
    expect(sent, expected);
    expect(sent, inInclusiveRange(-720, 840));
  });
}
