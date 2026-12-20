import 'dart:convert';

/// Structurally valid JWT for local owner-claim tests; not a signed credential.
String testJwt(String userId) {
  String encode(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${encode({'alg': 'HS256', 'typ': 'JWT'})}.${encode({'sub': userId})}.dGVzdC1zaWduYXR1cmU';
}
