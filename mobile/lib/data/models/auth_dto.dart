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
class CredentialsRequest {
  final String login;
  final String password;
  final String? guestId;

  const CredentialsRequest({
    required this.login,
    required this.password,
    this.guestId,
  });

  Map<String, dynamic> toJson() {
    return {
      'login': login,
      'password': password,
      if (guestId != null) 'guest_id': guestId,
    };
  }
}

/// Request to `/api/v1/auth/guest`
class GuestRequest {
  final String? guestId;
  final String carId;

  const GuestRequest({
    this.guestId,
    this.carId = 'haval_jolion_15t_4wd',
  });

  Map<String, dynamic> toJson() {
    return {
      if (guestId != null) 'guest_id': guestId,
      'car_id': carId,
    };
  }
}
