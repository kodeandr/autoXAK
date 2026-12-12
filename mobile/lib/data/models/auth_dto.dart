/// Response from `/api/v1/auth/guest`, `/login`, `/register`, `/me`
class AuthTokenResponse {
  final String token;
  final String userId;
  final String name;
  final String carId;
  final bool isGuest;
  final bool isNewUser;
  final String status;

  const AuthTokenResponse({
    required this.token,
    required this.userId,
    required this.name,
    required this.carId,
    required this.isGuest,
    this.isNewUser = false,
    this.status = 'ok',
  });

  factory AuthTokenResponse.fromJson(Map<String, dynamic> json) {
    return AuthTokenResponse(
      token: json['token'] as String,
      userId: json['user_id'] as String,
      name: json['name'] as String,
      carId: json['car_id'] as String? ?? 'haval_jolion_15t_4wd',
      isGuest: json['is_guest'] as bool? ?? false,
      isNewUser: json['is_new_user'] as bool? ?? false,
      status: json['status'] as String? ?? 'ok',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'token': token,
      'user_id': userId,
      'name': name,
      'car_id': carId,
      'is_guest': isGuest,
      'is_new_user': isNewUser,
      'status': status,
    };
  }
}

/// Request to `/api/v1/auth/register` or `/login`
class CredentialsPayload {
  final String login;
  final String password;
  final String? guestId;

  const CredentialsPayload({
    required this.login,
    required this.password,
    this.guestId,
  });

  factory CredentialsPayload.fromJson(Map<String, dynamic> json) {
    return CredentialsPayload(
      login: json['login'] as String,
      password: json['password'] as String,
      guestId: json['guest_id'] as String? ?? json['guestId'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'login': login,
      'password': password,
      if (guestId != null) 'guest_id': guestId,
    };
  }
}

/// Deprecated: Use CredentialsPayload instead
typedef CredentialsRequest = CredentialsPayload;

/// Request to `/api/v1/auth/guest`
class GuestPayload {
  final String? guestId;
  final String carId;

  const GuestPayload({
    this.guestId,
    this.carId = 'haval_jolion_15t_4wd',
  });

  factory GuestPayload.fromJson(Map<String, dynamic> json) {
    return GuestPayload(
      guestId: json['guest_id'] as String? ?? json['guestId'] as String?,
      carId: json['car_id'] as String? ?? json['carId'] as String? ?? 'haval_jolion_15t_4wd',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (guestId != null) 'guest_id': guestId,
      'car_id': carId,
    };
  }
}

/// Deprecated: Use GuestPayload instead
typedef GuestRequest = GuestPayload;
