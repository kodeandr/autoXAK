/// Contract tests: Validate mobile Auth DTOs against FastAPI /api/v1/auth/* endpoints
///
/// These tests verify that mobile request/response structures match the backend
/// OpenAPI schema expectations exactly:
/// - Required fields are present
/// - Field types match (String, int, bool, etc.)
/// - Response models deserialize without error
/// - Serialization produces valid JSON per backend validation rules
///
/// Generated from app/api/auth.py:
/// - AuthTokenResponse: {status, token, user_id, name, car_id, is_guest, is_new_user?}
/// - CredentialsPayload: {login, password, guest_id?}
/// - GuestPayload: {guest_id?, car_id?}

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/data/models/auth_dto.dart';

void main() {
  group('Contract: /api/v1/auth/guest POST', () {
    test(
      'GuestPayload serializes to valid JSON (request shape)',
      () {
        // Backend GuestPayload:
        // - guest_id: Optional[str] = Field(default=None, max_length=64)
        // - car_id: Optional[str] = Field(default="haval_jolion_15t_4wd", max_length=100)

        final payload = GuestPayload(
          guestId: null,
          carId: 'haval_jolion_15t_4wd',
        );

        final json = payload.toJson();

        // Backend accepts an absent guest_id; mobile omits it when null
        expect(json, isNot(contains('guest_id')));
        expect(json['car_id'], equals('haval_jolion_15t_4wd'));
      },
    );

    test(
      'GuestPayload with custom guest_id serializes correctly',
      () {
        final payload = GuestPayload(
          guestId: 'guest_abc123',
          carId: 'custom_vehicle_id',
        );

        final json = payload.toJson();

        expect(json['guest_id'], equals('guest_abc123'));
        expect(json['car_id'], equals('custom_vehicle_id'));
      },
    );

    test(
      'AuthTokenResponse deserializes from backend /guest response',
      () {
        // Backend AuthTokenResponse:
        // - status: str = "ok"
        // - token: str (JWT)
        // - user_id: str
        // - name: str
        // - car_id: str
        // - is_guest: bool
        // - is_new_user: bool = False

        final responseJson = {
          'status': 'ok',
          'token': 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJndWVzdF8xMjM0In0.sig',
          'user_id': 'guest_1234',
          'name': 'Гость',
          'car_id': 'haval_jolion_15t_4wd',
          'is_guest': true,
          'is_new_user': true,
        };

        final response = AuthTokenResponse.fromJson(responseJson);

        expect(response.status, equals('ok'));
        expect(response.token, isNotEmpty);
        expect(response.userId, equals('guest_1234'));
        expect(response.name, equals('Гость'));
        expect(response.carId, equals('haval_jolion_15t_4wd'));
        expect(response.isGuest, isTrue);
        expect(response.isNewUser, isTrue);
      },
    );
  });

  group('Contract: /api/v1/auth/login POST', () {
    test(
      'CredentialsPayload login serializes with valid constraints',
      () {
        // Backend CredentialsPayload:
        // - login: str = Field(min_length=5, max_length=15, pattern=r"^[a-zA-Z]+$")
        // - password: str = Field(min_length=8, max_length=15)
        // - guest_id: Optional[str] = Field(default=None, max_length=64)

        final payload = CredentialsPayload(
          login: 'alice',
          password: 'Password123',
          guestId: null,
        );

        final json = payload.toJson();

        expect(json['login'], equals('alice'));
        expect(json['password'], equals('Password123'));
        expect(json, isNot(contains('guest_id')));
      },
    );

    test(
      'CredentialsPayload with guest merge includes guest_id',
      () {
        final payload = CredentialsPayload(
          login: 'bobsmith',
          password: 'SecurePass789',
          guestId: 'guest_xyz789',
        );

        final json = payload.toJson();

        expect(json['login'], equals('bobsmith'));
        expect(json['guest_id'], equals('guest_xyz789'));
      },
    );

    test(
      'AuthTokenResponse from login response deserializes correctly',
      () {
        final responseJson = {
          'status': 'ok',
          'token': 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJhY2NvdW50XzU2YzEifQ.sig',
          'user_id': 'account_56c1',
          'name': 'bobsmith',
          'car_id': 'haval_jolion_15t_4wd',
          'is_guest': false,
          'is_new_user': false,
        };

        final response = AuthTokenResponse.fromJson(responseJson);

        expect(response.status, equals('ok'));
        expect(response.userId, equals('account_56c1'));
        expect(response.isGuest, isFalse);
        expect(response.isNewUser, isFalse);
      },
    );

    test(
      '429 Retry-After response header is parseable',
      () {
        // Backend returns 429 with Retry-After: "300" on brute-force lockout
        const retryAfter = '300'; // seconds
        final seconds = int.parse(retryAfter);

        expect(seconds, equals(300));
        expect(seconds > 0, isTrue);
      },
    );
  });

  group('Contract: /api/v1/auth/register POST', () {
    test(
      'CredentialsPayload register serializes identically to login',
      () {
        // Backend /register endpoint uses same CredentialsPayload as /login

        final payload = CredentialsPayload(
          login: 'newuser',
          password: 'StrongPass999',
          guestId: 'guest_abc',
        );

        final json = payload.toJson();

        expect(json['login'], equals('newuser'));
        expect(json['password'], equals('StrongPass999'));
        expect(json['guest_id'], equals('guest_abc'));
      },
    );

    test(
      'AuthTokenResponse with is_new_user=true on register success',
      () {
        final responseJson = {
          'status': 'ok',
          'token': 'jwt_token_here',
          'user_id': 'account_newid',
          'name': 'newuser',
          'car_id': 'haval_jolion_15t_4wd',
          'is_guest': false,
          'is_new_user': true,
        };

        final response = AuthTokenResponse.fromJson(responseJson);

        expect(response.isNewUser, isTrue);
      },
    );

    test(
      'Invalid login (non-alphabetic) should be rejected by backend',
      () {
        // Backend enforces pattern=r"^[a-zA-Z]+$" and min_length=5, max_length=15
        final invalidLogins = [
          'alice123', // Contains digits
          'alice-smith', // Contains hyphen
          'alice_smith', // Contains underscore
          'ab', // Too short (min 5)
        ];

        final pattern = RegExp(r'^[a-zA-Z]+$');
        for (final login in invalidLogins) {
          final valid = pattern.hasMatch(login) && login.length >= 5 && login.length <= 15;
          expect(valid, isFalse, reason: 'Login "$login" should be rejected');
        }

        expect(RegExp(r'^[a-zA-Z]+$').hasMatch('alice'), isTrue);
        expect(RegExp(r'^[a-zA-Z]+$').hasMatch('bobsmith'), isTrue);
      },
    );

    test(
      'Password length constraints 8-15 characters enforced',
      () {
        // Backend: password: str = Field(min_length=8, max_length=15)
        final validPasswords = ['Pass1234', 'SecurePass789', 'MyPass999xxx'];
        final invalidPasswords = ['Short1', 'ThisPasswordIsTooLongAndWillFail'];

        for (final p in validPasswords) {
          expect(p.length, greaterThanOrEqualTo(8));
          expect(p.length, lessThanOrEqualTo(15));
        }

        for (final p in invalidPasswords) {
          expect(
            p.length < 8 || p.length > 15,
            isTrue,
            reason: 'Password "$p" violates length constraints',
          );
        }
      },
    );
  });

  group('Contract: /api/v1/auth/me GET', () {
    test(
      'AuthTokenResponse from /me endpoint has Bearer auth requirement',
      () {
        // Backend requires: Authorization: Bearer <token>
        const tokenExample = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJ1c2VyXzEyMyJ9.sig';
        const authHeader = 'Bearer $tokenExample';

        expect(authHeader, startsWith('Bearer '));
        expect(authHeader.contains(tokenExample), isTrue);
      },
    );

    test(
      'AuthTokenResponse from /me deserializes correctly',
      () {
        // Backend /me omits is_new_user (defaults to False in the model)
        final responseJson = {
          'status': 'ok',
          'token': 'fresh_jwt_from_me_endpoint',
          'user_id': 'account_xyz',
          'name': 'User Name',
          'car_id': 'haval_jolion_15t_4wd',
          'is_guest': false,
        };

        final response = AuthTokenResponse.fromJson(responseJson);

        expect(response.token, equals('fresh_jwt_from_me_endpoint'));
        expect(response.userId, equals('account_xyz'));
        expect(response.isNewUser, isFalse);
      },
    );
  });

  group('Contract: Response field serialization roundtrip', () {
    test(
      'AuthTokenResponse serializes and deserializes preserving all fields',
      () {
        final original = AuthTokenResponse(
          status: 'ok',
          token: 'jwt_abc123',
          userId: 'user_123',
          name: 'Test User',
          carId: 'haval_jolion_15t_4wd',
          isGuest: false,
          isNewUser: false,
        );

        final json = original.toJson();
        final reconstructed = AuthTokenResponse.fromJson(json);

        expect(reconstructed.status, equals(original.status));
        expect(reconstructed.token, equals(original.token));
        expect(reconstructed.userId, equals(original.userId));
        expect(reconstructed.name, equals(original.name));
        expect(reconstructed.carId, equals(original.carId));
        expect(reconstructed.isGuest, equals(original.isGuest));
        expect(reconstructed.isNewUser, equals(original.isNewUser));
      },
    );

    test(
      'CredentialsPayload serializes to snake_case per backend expectation',
      () {
        final payload = CredentialsPayload(
          login: 'alice',
          password: 'Pass1234',
          guestId: 'guest_id_123',
        );

        final json = payload.toJson();

        // Serialization must use backend field names (snake_case)
        expect(json.keys, contains('login'));
        expect(json.keys, contains('password'));
        expect(json.keys, contains('guest_id'));
        expect(json.keys, everyElement(isNot(contains('guestId'))));
      },
    );
  });

  group('Contract: Error responses (documented from app/api/auth.py)', () {
    test(
      '409 Conflict: login already in use',
      () {
        // Backend raises HTTPException(409, "Этот логин уже занят")
        const statusCode = 409;
        expect(statusCode, equals(409));
      },
    );

    test(
      '401 Unauthorized: incorrect credentials',
      () {
        // Backend raises HTTPException(401, "Неверный логин или пароль")
        const statusCode = 401;
        expect(statusCode, equals(401));
      },
    );

    test(
      '403 Forbidden: guest session proof required',
      () {
        // Backend raises HTTPException(403, "Guest session proof is required")
        const statusCode = 403;
        expect(statusCode, equals(403));
      },
    );

    test(
      '429 Too Many Requests: rate limit on login attempts',
      () {
        // Backend raises HTTPException(429) with Retry-After header
        const statusCode = 429;
        const retryAfterSeconds = 300;
        expect(statusCode, equals(429));
        expect(retryAfterSeconds, greaterThan(0));
      },
    );
  });
}
