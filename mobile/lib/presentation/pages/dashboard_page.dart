import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/auth_provider.dart';
import '../../providers/dashboard_provider.dart';
import '../../data/services/crash_recovery_manager.dart';
import '../../providers/recovery_provider.dart';
import '../../providers/recording_provider.dart';
import '../../providers/sync_provider.dart';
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
            title: const Text(
              'autoXAK',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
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
                  _buildStartTripButton(context, ref),
                  const SizedBox(height: 16),
                  _buildCrashRecoveryBanner(context, ref),
                ],
              ),
            ),
          ),
        );
      },
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, stackTrace) =>
          Scaffold(body: Center(child: Text('Не удалось загрузить данные'))),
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
                  const Text(
                    'Автомобиль',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.colorTextSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${session.carId}',
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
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
            const Text(
              'Копилка',
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.colorTextSecondary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '450 ₽',
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '12 поездок',
              style: TextStyle(
                fontSize: 13,
                color: AppTheme.colorTextSecondary,
              ),
            ),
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
              const Text(
                '7 дней',
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: 0.6,
                backgroundColor: AppTheme.colorBgElevated,
                color: AppTheme.colorAccentGreen,
                minHeight: 6,
              ),
              const SizedBox(height: 8),
              Text(
                '${progress.savingsRubles.toStringAsFixed(0)} ₽ за неделю',
                style: const TextStyle(fontSize: 13),
              ),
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
                const Text(
                  'Статус привидения',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.colorTextSecondary,
                  ),
                ),
                const Text(
                  'базовый лихач',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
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
                const Text(
                  'Поездок',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.colorTextSecondary,
                  ),
                ),
                const Text(
                  '12',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStartTripButton(BuildContext context, WidgetRef ref) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: ref.watch(recordingSessionProvider).isBusy
            ? null
            : () async {
                if (ref.read(recordingSessionProvider).isRecording) {
                  context.go('/active_trip');
                  return;
                }
                await context.push('/permissions');
                if (context.mounted) ref.invalidate(recoverableSessionProvider);
              },
        child: const Text('Начать поездку'),
      ),
    );
  }

  Widget _buildCrashRecoveryBanner(BuildContext context, WidgetRef ref) {
    final recovery = ref.watch(recoverableSessionProvider);
    final recording = ref.watch(recordingSessionProvider);
    return recovery.when(
      loading: () => const SizedBox(),
      error: (error, stack) =>
          const Text('Не удалось проверить незавершённую поездку'),
      data: (trip) {
        if (trip == null || recording.isRecording) return const SizedBox();
        Future<void> recover(bool resume) async {
          try {
            if (resume) {
              await ref
                  .read(recordingSessionProvider.notifier)
                  .startTrip(
                    userId: trip.userId,
                    carId: trip.carId,
                    recovered: trip,
                  );
              if (context.mounted) context.go('/active_trip');
            } else {
              final db = await ref.read(appDatabaseProvider.future);
              await CrashRecoveryManager(db)
                  .finishRecoveredTrip(trip.sessionId, userId: trip.userId);
            }
            ref.invalidate(recoverableSessionProvider);
            ref.invalidate(syncQueueProvider);
            ref.invalidate(syncQueueCountProvider);
            ref.invalidate(syncStatusLabelProvider);
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Не удалось восстановить поездку. Данные сохранены на устройстве.',
                  ),
                ),
              );
            }
          }
        }

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.colorBgCard,
            borderRadius: BorderRadius.circular(AppTheme.radiusMD),
            border: Border.all(color: AppTheme.colorBorderCard),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Незавершённая поездка',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              const Text(
                'Запись сохранена на устройстве. Продолжите поездку или сохраните записанную часть.',
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: recording.isBusy ? null : () => recover(true),
                  child: const Text('Продолжить запись'),
                ),
              ),
              TextButton(
                onPressed: recording.isBusy ? null : () => recover(false),
                child: const Text('Завершить и сохранить'),
              ),
            ],
          ),
        );
      },
    );
  }
}
