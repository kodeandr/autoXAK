import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../../providers/dashboard_provider.dart';
import '../../data/services/crash_recovery_manager.dart';
import '../../data/datasources/local/app_database.dart';
import '../widgets/theme.dart';

/// Dashboard page — main app hub with vehicle banner, savings, and trip CTA
class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);

    return authState.when(
      data: (session) {
        if (session == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            context.go('/auth');
          });
          return const SizedBox();
        }

        return Scaffold(
          backgroundColor: AppTheme.colorBgRoot,
          appBar: AppBar(
            title: const Text('autoXAK', style: TextStyle(fontWeight: FontWeight.w700)),
            centerTitle: false,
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
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildVehicleBanner(context, session),
                  const SizedBox(height: 16),
                  _buildSavingsCard(context),
                  const SizedBox(height: 16),
                  _buildProgressCard(ref, session.userId),
                  const SizedBox(height: 16),
                  _buildGhostStatusCard(),
                  const SizedBox(height: 16),
                  _buildTripCountCard(),
                  const SizedBox(height: 20),
                  _buildStartTripButton(context),
                  const SizedBox(height: 16),
                  _buildCrashRecoveryBanner(context),
                ],
              ),
            ),
          ),
        );
      },
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (error, stackTrace) => Scaffold(
        body: Center(
          child: Text('Не удалось загрузить данные'),
        ),
      ),
    );
  }

  Widget _buildVehicleBanner(BuildContext context, session) {
    return GestureDetector(
      onTap: () => context.push('/garage'),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.colorBgCard,
          borderRadius: BorderRadius.circular(AppTheme.radiusMD),
          border: Border.all(color: AppTheme.colorBorderCard),
        ),
        child: Row(
          children: [
            const Icon(Icons.directions_car, color: AppTheme.colorAccentGreen),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Автомобиль',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.colorTextSecondary,
                      )),
                  const SizedBox(height: 2),
                  Text('${session.carId}',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                      )),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppTheme.colorTextSecondary),
          ],
        ),
      ),
    );
  }

  Widget _buildSavingsCard(BuildContext context) {
    return GestureDetector(
      onTap: () => context.push('/history'),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.colorBgCard,
          borderRadius: BorderRadius.circular(AppTheme.radiusMD),
          border: Border.all(color: AppTheme.colorBorderCard),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Копилка',
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.colorTextSecondary,
                )),
            const SizedBox(height: 8),
            const Text('450 ₽',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                )),
            const SizedBox(height: 8),
            Text('12 поездок',
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.colorTextSecondary,
                )),
          ],
        ),
      ),
    );
  }

  Widget _buildProgressCard(WidgetRef ref, String userId) {
    final progressState = ref.watch(dashboardProvider(userId));

    return progressState.when(
      data: (progress) {
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.colorBgCard,
            borderRadius: BorderRadius.circular(AppTheme.radiusMD),
            border: Border.all(color: AppTheme.colorBorderCard),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('7 дней',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.colorTextSecondary,
                  )),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: 0.6,
                backgroundColor: AppTheme.colorBgElevated,
                color: AppTheme.colorAccentGreen,
                minHeight: 6,
              ),
              const SizedBox(height: 8),
              Text('${progress.savingsRubles.toStringAsFixed(0)} ₽ за неделю',
                  style: const TextStyle(fontSize: 13)),
            ],
          ),
        );
      },
      loading: () => const SizedBox(
        height: 100,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, stackTrace) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.colorBgCard,
          borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        ),
        child: const Text('Не удалось загрузить данные о прогрессе'),
      ),
    );
  }

  Widget _buildGhostStatusCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.colorBgElevated,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
      ),
      child: Row(
        children: [
          const Icon(Icons.emoji_events, color: AppTheme.colorAccentYellow),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Статус привидения',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.colorTextSecondary,
                    )),
                const Text('базовый лихач',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTripCountCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.colorBgElevated,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
      ),
      child: Row(
        children: [
          const Icon(Icons.route, color: AppTheme.colorAccentBlue),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Поездок',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.colorTextSecondary,
                    )),
                const Text('12',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStartTripButton(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: () => context.push('/permissions'),
        child: const Text('Начать поездку'),
      ),
    );
  }

  Widget _buildCrashRecoveryBanner(BuildContext context) {
    return FutureBuilder<AppDatabase>(
      future: AppDatabase.open(),
      builder: (context, dbSnapshot) {
        if (!dbSnapshot.hasData) return const SizedBox();
        final db = dbSnapshot.data!;

        return FutureBuilder<ActiveTripRow?>(
          future: CrashRecoveryManager(db).checkForRecoverableSession(),
          builder: (context, recoverSnapshot) {
            if (recoverSnapshot.hasData && recoverSnapshot.data != null) {
              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.colorAccentYellow.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(AppTheme.radiusMD),
                  border: Border.all(
                      color:
                          AppTheme.colorAccentYellow.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber,
                        color: AppTheme.colorAccentYellow),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Неполная поездка',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.colorTextPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Поездка менее 12 часов назад не была завершена. Хотите продолжить?',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.colorTextSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }
            return const SizedBox();
          },
        );
      },
    );
  }
}
