import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../widgets/privacy_policy_link.dart';
import '../widgets/theme.dart';
import '../../domain/models/auth_exception.dart';
import '../../providers/auth_provider.dart';

/// Auth Screen — Welcome / Login / Register
class AuthPage extends ConsumerStatefulWidget {
  const AuthPage({super.key});

  @override
  ConsumerState<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends ConsumerState<AuthPage> {
  late TextEditingController _loginCtrl;
  late TextEditingController _passCtrl;
  String _mode = 'welcome'; // 'welcome', 'login', 'register'
  String? _error;
  bool _loading = false;

  /// Seconds left before the backend accepts another login attempt.
  int _retryAfterSeconds = 0;
  Timer? _countdown;

  @override
  void initState() {
    super.initState();
    _loginCtrl = TextEditingController();
    _passCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _countdown?.cancel();
    _loginCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  void _setMode(String m) {
    if (_loading) return;
    setState(() {
      _mode = m;
      _error = null;
      _loginCtrl.clear();
      _passCtrl.clear();
    });
  }

  /// Start the real `Retry-After` countdown and re-enable the button at 0.
  void _startLockout(int seconds) {
    _countdown?.cancel();
    setState(() {
      _retryAfterSeconds = seconds;
      _error = _rateLimitMessage(seconds);
    });
    if (seconds <= 0) return;

    _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _retryAfterSeconds--;
        _error = _retryAfterSeconds > 0
            ? _rateLimitMessage(_retryAfterSeconds)
            : null;
        if (_retryAfterSeconds <= 0) timer.cancel();
      });
    });
  }

  String _rateLimitMessage(int seconds) =>
      'Слишком много попыток. Повторите через $seconds с';

  /// Show a typed auth failure; a 429 uses the backend's exact wait time.
  void _showAuthError(Object error) {
    if (error is AuthException) {
      if (error.isRateLimited) {
        final seconds = error.retryAfterSeconds;
        if (seconds != null) {
          _startLockout(seconds);
        } else {
          setState(() => _error = error.message);
        }
        return;
      }
      setState(() => _error = error.message);
      return;
    }
    setState(() => _error = 'Не удалось выполнить вход');
  }

  Future<void> _continueAsGuest() async {
    if (_loading) return;
    final authNotifier = ref.read(authProvider.notifier);
    setState(() => _loading = true);
    try {
      await authNotifier.continueAsGuest();
      if (mounted &&
          ref
              .read(authProvider)
              .maybeWhen(data: (s) => s != null, orElse: () => false)) {
        context.go('/');
      }
    } catch (e) {
      if (mounted) _showAuthError(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submit(String mode) async {
    if (_loading) return;
    final loginErr = RegExp(r'^[a-zA-Z]{5,15}$').hasMatch(_loginCtrl.text)
        ? null
        : 'Используйте 5–15 латинских букв';
    final passErr = _passCtrl.text.length >= 8 && _passCtrl.text.length <= 15
        ? null
        : 'Пароль: 8–15 символов';

    if (loginErr != null || passErr != null) {
      setState(
        () => _error = [loginErr, passErr].whereType<String>().join('; '),
      );
      return;
    }

    if (_retryAfterSeconds > 0) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    final authNotifier = ref.read(authProvider.notifier);
    try {
      if (mode == 'register') {
        await authNotifier.register(
          login: _loginCtrl.text,
          password: _passCtrl.text,
        );
      } else {
        await authNotifier.login(
          login: _loginCtrl.text,
          password: _passCtrl.text,
        );
      }

      if (mounted &&
          ref
              .read(authProvider)
              .maybeWhen(data: (s) => s != null, orElse: () => false)) {
        context.go('/');
      }
    } catch (e) {
      if (mounted) _showAuthError(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool get _submitDisabled => _loading || _retryAfterSeconds > 0;

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_loading, child: _buildContent(context));

  Widget _buildContent(BuildContext context) {
    if (_mode == 'welcome') {
      return Scaffold(
        backgroundColor: AppTheme.colorBgRoot,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            child: Column(
              children: [
                // Hero mirrors static/login.html: the lime speedometer, the
                // wordmark, and nothing else. No tagline, no car glyph.
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const _SpeedometerMark(),
                      const SizedBox(height: 28),
                      const Text(
                        'autoXAK',
                        style: TextStyle(
                          fontSize: 44,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.8,
                          color: AppTheme.colorTextPrimary,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _loading ? null : _continueAsGuest,
                    child: const Text('Продолжить как гость'),
                  ),
                ),
                const SizedBox(height: 12),
                // Secondary actions are dark surfaces with a hairline border,
                // exactly as the web's .btn-yandex — never a lime fill.
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _loading ? null : () => _setMode('login'),
                    child: const Text('Войти'),
                  ),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: _loading ? null : () => _setMode('register'),
                  child: const Text('Зарегистрироваться'),
                ),
                const PrivacyPolicyLink(showFootnote: true),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  _AuthErrorBox(message: _error!),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final isRegister = _mode == 'register';
    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _loading ? null : () => _setMode('welcome'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.colorTextPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  child: const Text('← Назад'),
                ),
              ),
              const SizedBox(height: 32),
              Text(
                isRegister ? 'Создать аккаунт' : 'Вход',
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.colorTextPrimary,
                ),
              ),
              if (isRegister) ...[
                const SizedBox(height: 8),
                const Text(
                  'Сохраняйте историю поездок и возвращайтесь к результатам',
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.5,
                    color: AppTheme.colorTextSecondary,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              TextFormField(
                controller: _loginCtrl,
                decoration: const InputDecoration(
                  labelText: 'Логин',
                  hintText: 'Введите логин',
                  helperText: 'От 5 до 15 латинских букв, без цифр и пробелов',
                ),
                enabled: !_loading,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _passCtrl,
                decoration: const InputDecoration(
                  labelText: 'Пароль',
                  hintText: 'Введите пароль',
                  helperText: '8–15 символов',
                ),
                obscureText: true,
                enabled: !_loading,
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                _AuthErrorBox(message: _error!),
              ],
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: _submitDisabled ? null : () => _submit(_mode),
                child: _loading
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(isRegister ? 'Создать аккаунт' : 'Войти'),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: _loading
                    ? null
                    : () => _setMode(isRegister ? 'login' : 'register'),
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.colorTextSecondary,
                ),
                child: Text(
                  isRegister
                      ? 'Уже есть аккаунт? Войти'
                      : 'Нет аккаунта? Зарегистрироваться',
                ),
              ),
              const PrivacyPolicyLink(showFootnote: true),
            ],
          ),
        ),
      ),
    );
  }
}

/// The lime speedometer mark from static/login.html, redrawn as a widget so
/// the app and the web share one brand image instead of a generic car icon.
class _SpeedometerMark extends StatelessWidget {
  const _SpeedometerMark();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 176,
      height: 166,
      child: CustomPaint(painter: _SpeedometerPainter()),
    );
  }
}

class _SpeedometerPainter extends CustomPainter {
  // Same viewBox as the SVG on the web.
  static const double _vw = 180;
  static const double _vh = 170;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / _vw;
    final sy = size.height / _vh;
    final stroke = Paint()
      ..color = AppTheme.colorAccentLime
      ..strokeWidth = 5.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    Offset p(double x, double y) => Offset(x * sx, y * sy);
    void line(double x1, double y1, double x2, double y2) =>
        canvas.drawLine(p(x1, y1), p(x2, y2), stroke);

    // Semicircular speedometer arc (centre 90,86, radius 56).
    final arcRect = Rect.fromCenter(
      center: p(90, 86),
      width: 112 * sx,
      height: 112 * sy,
    );
    canvas.drawArc(arcRect, 3.14159265, 3.14159265, false, stroke);

    // Five inner scale ticks.
    line(48, 84, 57, 84);
    line(60.3, 54.3, 66.7, 60.7);
    line(90, 42, 90, 51);
    line(119.7, 54.3, 113.3, 60.7);
    line(132, 84, 123, 84);

    // Needle hub and needle.
    canvas.drawCircle(
      p(90, 84),
      7.5 * sx,
      Paint()
        ..color = AppTheme.colorBgRoot
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(p(90, 84), 7.5 * sx, stroke);
    line(95.3, 78.7, 111.5, 62.5);

    // Falling-cost polyline and its arrowhead.
    final falling = Path()
      ..moveTo(36 * sx, 108 * sy)
      ..lineTo(58 * sx, 108 * sy)
      ..lineTo(76 * sx, 126 * sy)
      ..lineTo(97 * sx, 126 * sy);
    canvas.drawPath(falling, stroke);
    final arrow = Path()
      ..moveTo(88 * sx, 117 * sy)
      ..lineTo(98 * sx, 126 * sy)
      ..lineTo(88 * sx, 135 * sy);
    canvas.drawPath(arrow, stroke);

    // Rouble coin.
    canvas.drawCircle(p(129, 129), 21 * sx, stroke);
    line(124, 117, 124, 141);
    final rouble = Path()
      ..moveTo(124 * sx, 117 * sy)
      ..lineTo(131.5 * sx, 117 * sy)
      ..cubicTo(
        136.5 * sx,
        117 * sy,
        136.5 * sx,
        129 * sy,
        131.5 * sx,
        129 * sy,
      )
      ..lineTo(120 * sx, 129 * sy);
    canvas.drawPath(rouble, stroke);
    line(120, 135.5, 132, 135.5);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// The web renders failures in lime on a dark surface (`.auth-error`), not in
/// red — red is reserved for genuinely negative numbers.
class _AuthErrorBox extends StatelessWidget {
  const _AuthErrorBox({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.colorBgModal,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: const TextStyle(
          fontSize: 13,
          height: 1.5,
          color: AppTheme.colorAccentLime,
        ),
      ),
    );
  }
}
