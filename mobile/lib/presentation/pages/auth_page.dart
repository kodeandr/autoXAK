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
        body: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              vertical: MediaQuery.of(context).padding.top + 32,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.directions_car,
                  size: 80,
                  color: AppTheme.colorAccentLime,
                ),
                SizedBox(height: 28),
                Text(
                  'autoXAK',
                  style: TextStyle(
                    fontSize: 44,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.colorTextPrimary,
                  ),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: 24),
                Text(
                  'Экономь на топливе,\nездя спокойнее',
                  style: TextStyle(
                    fontSize: 16,
                    color: AppTheme.colorTextSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: 48),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _loading ? null : _continueAsGuest,
                    child: Text('Начать как гость'),
                  ),
                ),
                SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _loading ? null : () => _setMode('login'),
                    child: Text('Вход'),
                  ),
                ),
                SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _loading ? null : () => _setMode('register'),
                    child: Text('Регистрация'),
                  ),
                ),
                SizedBox(height: 24),
                const PrivacyPolicyLink(showFootnote: true),
              ],
            ),
          ),
        ),
      );
    }

    final isRegister = _mode == 'register';
    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(Icons.arrow_back),
          onPressed: _loading ? null : () => _setMode('welcome'),
        ),
        title: Text(isRegister ? 'Регистрация' : 'Вход'),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: Column(
          children: [
            SizedBox(height: 24),
            TextFormField(
              controller: _loginCtrl,
              decoration: InputDecoration(
                labelText: 'Логин',
                hintText: '5–15 латинских букв',
              ),
              enabled: !_loading,
            ),
            SizedBox(height: 16),
            TextFormField(
              controller: _passCtrl,
              decoration: InputDecoration(
                labelText: 'Пароль',
                hintText: '8–15 символов',
              ),
              obscureText: true,
              enabled: !_loading,
            ),
            if (_error != null) ...[
              SizedBox(height: 16),
              Container(
                padding: EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.colorBgCard,
                  border: Border.all(color: AppTheme.colorAccentRed),
                  borderRadius: BorderRadius.circular(AppTheme.radiusMD),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(color: AppTheme.colorAccentRed),
                ),
              ),
            ],
            SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _submitDisabled ? null : () => _submit(_mode),
                child: _loading
                    ? SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(isRegister ? 'Зарегистрироваться' : 'Войти'),
              ),
            ),
            SizedBox(height: 16),
            const PrivacyPolicyLink(showFootnote: true),
          ],
        ),
      ),
    );
  }
}
