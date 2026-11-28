import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../widgets/theme.dart';

/// Dashboard page — main app hub
class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);

    return authState.when(
      data: (session) {
        if (session == null) {
          // Not authenticated, redirect to auth
          WidgetsBinding.instance.addPostFrameCallback((_) {
            context.go('/auth');
          });
          return const SizedBox();
        }

        return Scaffold(
          backgroundColor: AppTheme.colorBgRoot,
          appBar: AppBar(
            title: const Text('autoXAK Dashboard'),
            actions: [
              IconButton(
                icon: const Icon(Icons.logout),
                onPressed: () async {
                  await ref.read(authProvider.notifier).logout();
                  if (context.mounted) context.go('/auth');
                },
              ),
            ],
          ),
          body: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Welcome, ${session.name}!',
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                Text(
                  'User ID: ${session.userId}',
                  style: const TextStyle(color: AppTheme.colorTextSecondary),
                ),
                Text(
                  'Car: ${session.carId}',
                  style: const TextStyle(color: AppTheme.colorTextSecondary),
                ),
                Text(
                  'Guest: ${session.isGuest ? 'Yes' : 'No'}',
                  style: const TextStyle(color: AppTheme.colorTextSecondary),
                ),
              ],
            ),
          ),
        );
      },
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (error, stackTrace) => Scaffold(
        body: Center(
          child: Text('Error: $error'),
        ),
      ),
    );
  }
}
