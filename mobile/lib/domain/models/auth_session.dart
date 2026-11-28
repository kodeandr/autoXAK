/// User session model — domain layer
class AuthSession {
  final String userId;
  final String token;
  final String name;
  final String carId;
  final bool isGuest;

  const AuthSession({
    required this.userId,
    required this.token,
    required this.name,
    required this.carId,
    required this.isGuest,
  });

  /// Copy with override for specific fields
  AuthSession copyWith({
    String? userId,
    String? token,
    String? name,
    String? carId,
    bool? isGuest,
  }) {
    return AuthSession(
      userId: userId ?? this.userId,
      token: token ?? this.token,
      name: name ?? this.name,
      carId: carId ?? this.carId,
      isGuest: isGuest ?? this.isGuest,
    );
  }
}
