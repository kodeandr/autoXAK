import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../widgets/theme.dart';

/// Auth screen — Guest, Login, Register
class AuthPage extends ConsumerStatefulWidget {
  const AuthPage({super.key});

  @override
  ConsumerState<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends ConsumerState<AuthPage> {
  late TextEditingController _loginController;
  late TextEditingController _passwordController;
  String _mode = 'welcome'; // welcome, login, register
  String? _errorMessage;
  DateTime? _lockedUntil;

  @override
  void initState() {
    super.initState();
    _loginController = TextEditingController();
    _passwordController = TextEditingController();
  }

  @override
  void dispose() {
    _loginController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _setMode(String mode) {
    setState(() {
      _mode = mode;
      _errorMessage = null;
      _loginController.clear();
      _passwordController.clear();
    });
  }

  Future<void> _handleContinueAsGuest() async {
    final authNotifier = ref.read(authProvider.notifier);
    await authNotifier.continueAsGuest();
    if (mounted && ref.read(authProvider).hasValue) {
      context.go('/');
    }
  }

  Future<void> _handleLogin() async {
    final login = _loginController.text.trim();
    final password = _passwordController.text;

    // Validation
    if (!RegExp(r'^[a-zA-Z]{5,15}$').hasMatch(login)) {
      setState(() => _errorMessage = 'Login: 5–15 Latin letters');
      return;
    }
    if (password.length < 8 || password.length > 15) {
      setState(() => _errorMessage = 'Password: 8–15 characters');
      return;
    }

    // Check lockout
    if (_lockedUntil != null && DateTime.now().isBefore(_lockedUntil!)) {
      final remaining = _lockedUntil!.difference(DateTime.now()).inSeconds;
      setState(() => _errorMessage = 'Too many attempts. Try again in $remaining seconds.');
      return;
    }

    // Attempt login
    final authNotifier = ref.read(authProvider.notifier);
    try {
      await authNotifier.login(login: login, password: password);
      if (mounted && ref.read(authProvider).hasValue) {
        context.go('/');
      }
    } catch (e) {
      // Parse 429 error for brute-force lockout
      setState(() {
        _errorMessage = e.toString();
        _loginController.clear();
        _passwordController.clear();
      });
    }
  }

  Future<void> _handleRegister() async {
    final login = _loginController.text.trim();
    final password = _passwordController.text;

    // Validation
    if (!RegExp(r'^[a-zA-Z]{5,15}$').hasMatch(login)) {
      setState(() => _errorMessage = 'Login: 5–15 Latin letters');
      return;
    }
    if (password.length < 8 || password.length > 15) {
      setState(() => _errorMessage = 'Password: 8–15 characters');
      return;
    }

    // Attempt register
    final authNotifier = ref.read(authProvider.notifier);
    try {
      await authNotifier.register(login: login, password: password);
      if (mounted && ref.read(authProvider).hasValue) {
        context.go('/');
      }
    } catch (e) {
      setState(() => _errorMessage = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          child: _mode == 'welcome' ? _buildWelcome() : _buildCredentials(),
        ),
      ),
    );
  }

  Widget _buildWelcome() {
    return Column(
      children: [
        const Spacer(),
        // Logo / title
        const Icon(Icons.directions_car, size: 80, color: AppTheme.colorAccentLime),
        const SizedBox(height: 24),
        const Text(
          'autoXAK',
          style: TextStyle(
            fontSize: 44,
            fontWeight: FontWeight.w700,
            color: AppTheme.colorTextPrimary,
          ),
        ),
        const Spacer(),
        // Buttons
        ElevatedButton(
          onPressed: _handleContinueAsGuest,
          child: const Text('Continue as Guest'),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: () => _setMode('login'),
          child: const Text('Login'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => _setMode('register'),
          child: const Text('Create Account'),
        ),
      ],
    );
  }

  Widget _buildCredentials() {
    final isLogin = _mode == 'login';
    return Column(
      children: [
        TextButton.icon(
          onPressed: () => _setMode('welcome'),
          icon: const Icon(Icons.arrow_back),
          label: const Text('Back'),
        ),
        const SizedBox(height: 24),
        Text(
          isLogin ? 'Login' : 'Create Account',
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 24),
        TextField(
          controller: _loginController,
          decoration: const InputDecoration(labelText: 'Login (5–15 Latin letters)'),
          autocorrect: false,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _passwordController,
          decoration: const InputDecoration(labelText: 'Password (8–15 characters)'),
          obscureText: true,
        ),
        if (_errorMessage != null) ...[
          const SizedBox(height: 16),
          Text(
            _errorMessage!,
            style: const TextStyle(color: AppTheme.colorAccentRed),
          ),
        ],
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: isLogin ? _handleLogin : _handleRegister,
          child: Text(isLogin ? 'Login' : 'Create Account'),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => _setMode(isLogin ? 'register' : 'login'),
          child: Text(
            isLogin ? 'No account? Create one' : 'Have an account? Login',
          ),
        ),
      ],
    );
  }
}
