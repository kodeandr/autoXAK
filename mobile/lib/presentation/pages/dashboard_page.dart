import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../domain/models/dashboard_snapshot.dart';
import '../../providers/auth_provider.dart';
import '../../providers/dashboard_provider.dart';
import '../../providers/vehicle_provider.dart';
import '../../data/services/crash_recovery_manager.dart';
import '../../providers/recovery_provider.dart';
import '../../providers/recording_provider.dart';
import '../../providers/sync_provider.dart';
import '../widgets/theme.dart';

/// Copy shown wherever a metric could not be confirmed by the server.
const String kNoData = 'нет данных';

/// Dashboard page — main app hub with vehicle banner, savings, and trip CTA.
///
/// Mirrors `static/index.html`: every number comes from `/dashboard`,
/// `/progress`, or the stored vehicle profile. Nothing here is a placeholder.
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
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: _SyncStatusBadge(),
              ),
              IconButton(
                tooltip: 'История поездок',
                icon: const Icon(Icons.history),
                onPressed: () => context.push('/history'),
              ),
              IconButton(
                tooltip: session.isGuest ? 'Войти в аккаунт' : 'Выйти',
                icon: const Icon(Icons.logout),
                onPressed: () async {
                  if (!session.isGuest) {
                    await ref.read(authProvider.notifier).logout();
                  }
                  if (context.mounted) context.go('/auth');
                },
              ),
            ],
          ),
          // The start CTA lives in a fixed footer, not at the bottom of the
          // scroll: the driver must see «Начать поездку» the instant the hub
          // opens, on a 360x640 phone and on the physical device alike, even
          // with a recovery banner and every card above it. Only the cards
          // scroll.
          body: Column(
            children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(dashboardSnapshotProvider);
                    ref.invalidate(dashboardProvider);
                    ref.invalidate(recoverableSessionProvider);
                    await ref.read(dashboardSnapshotProvider(session.userId).future);
                  },
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildCrashRecoveryBanner(context, ref),
                        _VehicleBanner(userId: session.userId),
                        const SizedBox(height: 12),
                        _SavingsCard(userId: session.userId),
                        const SizedBox(height: 12),
                        _RangeReserveCard(userId: session.userId),
                        const SizedBox(height: 12),
                        _ProgressCard(userId: session.userId),
                        const SizedBox(height: 12),
                        _TripCountCard(userId: session.userId),
                      ],
                    ),
                  ),
                ),
              ),
              _buildStartTripBar(context, ref),
            ],
          ),
        );
      },
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, stackTrace) =>
          Scaffold(body: Center(child: Text('Не удалось загрузить данные'))),
    );
  }

  /// Fixed footer holding the primary CTA. Scrolling content above it never
  /// pushes it off-screen.
  Widget _buildStartTripBar(BuildContext context, WidgetRef ref) {
    final recording = ref.watch(recordingSessionProvider);
    final label = recording.isRecording ? 'К поездке' : 'Начать поездку';
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.colorBgRoot,
        border: Border(top: BorderSide(color: AppTheme.colorBorderCard)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: recording.isBusy
                  ? null
                  : () async {
                      if (ref.read(recordingSessionProvider).isRecording) {
                        context.go('/active_trip');
                        return;
                      }
                      await context.push('/permissions');
                      if (context.mounted) {
                        ref.invalidate(recoverableSessionProvider);
                      }
                    },
              child: Text(label),
            ),
          ),
        ),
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

// ────────────────────────────────────────────────────────────────
// Cards
// ────────────────────────────────────────────────────────────────

class _CardShell extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _CardShell({required this.child, this.onTap});

  @override
  Widget build(BuildContext context) {
    final content = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: child,
    );
    if (onTap == null) return content;
    return GestureDetector(onTap: onTap, child: content);
  }
}

class _CardLabel extends StatelessWidget {
  final String text;
  const _CardLabel(this.text);

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 12, color: AppTheme.colorTextSecondary),
  );
}

/// Human-readable vehicle name and consumption; tapping it opens the garage.
class _VehicleBanner extends ConsumerWidget {
  final String userId;
  const _VehicleBanner({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicle = ref.watch(vehicleDisplayProvider(userId));
    final name = vehicle.asData?.value?.carName ?? 'Мой автомобиль';
    final consumption = vehicle.asData?.value?.fuelConsumptionL100Km;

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
            // The web's card icons are lime; green/blue accents are reserved
            // for status and do not exist in static/app.css.
            const Icon(Icons.directions_car, color: AppTheme.colorAccentLime),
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
                    name,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    consumption == null
                        ? 'расход: $kNoData'
                        : '${formatDecimal(consumption)} л/100 км',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.colorTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const Text(
              'Изменить',
              style: TextStyle(
                fontSize: 13,
                color: AppTheme.colorTextSecondary,
              ),
            ),
            const Icon(Icons.chevron_right, color: AppTheme.colorTextSecondary),
          ],
        ),
      ),
    );
  }
}

/// «Моя экономия» — total savings from `/dashboard`, never a placeholder.
class _SavingsCard extends ConsumerWidget {
  final String userId;
  const _SavingsCard({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(dashboardSnapshotProvider(userId));
    final data = snapshot.asData?.value;
    final savings = data?.totalSavingsRub;
    final month = data?.monthSavingsRub;
    final trips = data?.totalTrips;

    return _CardShell(
      onTap: () => context.push('/history'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardLabel('Моя экономия'),
          const SizedBox(height: 8),
          Text(
            savings == null ? kNoData : formatRubles(savings),
            style: const TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            snapshot.hasError
                ? 'Экономия недоступна без связи'
                : (trips == null || trips == 0)
                ? 'Экономия появится после поездки'
                : 'За месяц: ${month == null ? kNoData : formatRubles(month)}',
            style: const TextStyle(
              fontSize: 13,
              color: AppTheme.colorTextSecondary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'История поездок →',
            style: TextStyle(fontSize: 13, color: AppTheme.colorAccentLime),
          ),
        ],
      ),
    );
  }
}

/// «Банк автономности» — accumulated range reserve from `/dashboard`.
class _RangeReserveCard extends ConsumerWidget {
  final String userId;
  const _RangeReserveCard({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(dashboardSnapshotProvider(userId));
    final data = snapshot.asData?.value;

    return _CardShell(
      child: Row(
        children: [
          const Icon(Icons.local_gas_station, color: AppTheme.colorAccentLime),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardLabel('Банк автономности'),
                const SizedBox(height: 4),
                Text(
                  data?.rangeBankKm == null
                      ? kNoData
                      : '${formatDecimal(data!.rangeBankKm!)} км',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  data?.totalFuelSavedLiters == null
                      ? 'Топливо: $kNoData'
                      : 'Сэкономлено топлива: ${formatDecimal(data!.totalFuelSavedLiters!)} л',
                  style: const TextStyle(
                    fontSize: 12.5,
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
}

/// «Мой прогресс» — 7-day smoothness summary from `/progress` only.
class _ProgressCard extends ConsumerWidget {
  final String userId;
  const _ProgressCard({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(dashboardProvider(userId));

    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Мой прогресс',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          ...progress.when(
            loading: () => [const LinearProgressIndicator(minHeight: 4)],
            error: (_, stackTrace) => [
              const Text(
                'Не удалось загрузить прогресс',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 4),
              const Text(
                'Среднее за последние 7 дней',
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
            ],
            data: (data) => _progressBody(data),
          ),
        ],
      ),
    );
  }

  List<Widget> _progressBody(ProgressSnapshot data) {
    final average = data.average;
    final trips = data.tripCount;
    final delta = data.delta;

    return [
      // The score and the delta must share a 360px card. A Row sizes its
      // children to their intrinsic width and overflows by ~76px at that
      // width; Expanded lets the delta wrap instead of painting off-card.
      Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            average == null ? '—' : formatDecimal(average),
            style: const TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 4),
          const Text(
            '/ 100',
            style: TextStyle(fontSize: 13, color: AppTheme.colorTextSecondary),
          ),
          if (delta != null) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '${delta > 0 ? '+' : ''}${formatDecimal(delta)} пунктов',
                style: TextStyle(
                  fontSize: 13,
                  color: delta > 0
                      ? AppTheme.colorAccentGreen
                      : delta < 0
                      ? AppTheme.colorAccentRed
                      : AppTheme.colorTextSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 8),
      Text(
        trips == null
            ? 'Поездок за неделю: $kNoData'
            : 'Поездок за неделю: $trips',
        style: const TextStyle(fontSize: 13),
      ),
      const SizedBox(height: 4),
      Text(
        (data.sufficientData ?? false)
            ? 'Среднее за последние 7 дней; сравнение с предыдущими 7'
            : 'Недостаточно данных. Совершите поездку, чтобы увидеть прогресс.',
        style: const TextStyle(
          fontSize: 12,
          color: AppTheme.colorTextSecondary,
        ),
      ),
    ];
  }
}

/// «Поездок в базе» — lifetime count from `/dashboard`.
class _TripCountCard extends ConsumerWidget {
  final String userId;
  const _TripCountCard({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(dashboardSnapshotProvider(userId));
    final trips = snapshot.asData?.value.totalTrips;
    final distance = snapshot.asData?.value.totalDistanceKm;

    return _CardShell(
      child: Row(
        children: [
          const Icon(Icons.route, color: AppTheme.colorAccentYellow),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardLabel('Поездок в базе'),
                const SizedBox(height: 4),
                Text(
                  trips == null ? kNoData : '$trips',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  distance == null
                      ? 'Пробег: $kNoData'
                      : 'Пробег: ${formatDecimal(distance)} км',
                  style: const TextStyle(
                    fontSize: 12.5,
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
}

/// Sync badge — the same labels the PWA shows.
class _SyncStatusBadge extends ConsumerWidget {
  const _SyncStatusBadge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = ref.watch(syncStatusLabelProvider).asData?.value ?? 'Готов';
    final isProblem = label != 'Готов';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isProblem ? AppTheme.colorAccentLimeDim : AppTheme.colorBgCell,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          color: isProblem
              ? AppTheme.colorAccentLime
              : AppTheme.colorTextSecondary,
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────
// Formatting helpers (shared with the garage screen)
// ────────────────────────────────────────────────────────────────

/// `1234.56` → `1 234,6` with a non-breaking-space thousands separator.
String formatDecimal(double value, {int decimals = 1}) {
  final negative = value < 0;
  final fixed = value.abs().toStringAsFixed(decimals);
  final parts = fixed.split('.');
  final digits = parts.first;
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(' ');
    buffer.write(digits[i]);
  }
  // Whole numbers drop the ",0" tail, matching the web's `replace(/\.0$/,'')`.
  final tail = parts.length > 1 ? parts[1] : '';
  final fraction = tail.isEmpty || tail == '0' ? '' : ',$tail';
  return '${negative ? '−' : ''}$buffer$fraction';
}

/// `+450,8 ₽` — matches the web cockpit's signed-amount formatting.
String formatRubles(double value) {
  if (value == 0) return '0 ₽';
  return '${value > 0 ? '+' : ''}${formatDecimal(value)} ₽';
}
