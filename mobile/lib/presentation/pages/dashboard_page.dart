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
import '../widgets/app_bottom_nav_bar.dart';
import '../widgets/figma_kit.dart';
import '../widgets/theme.dart';

/// Copy shown wherever a metric could not be confirmed by the server.
const String kNoData = 'нет данных';

/// Dashboard page — the cockpit from the Figma hub screen.
///
/// Mirrors `static/index.html`: a wordmark header, a vehicle pill, the
/// «Расчётная экономия» card, «Мой прогресс» and two info cards, with the
/// «Начать поездку» CTA pinned above the tab bar. Every number comes from
/// `/dashboard` or `/progress`; nothing here is a placeholder.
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
          // The CTA and the tab bar sit outside the scroll area: the driver
          // must see «Начать поездку» the instant the hub opens, on a 360x640
          // phone and on the physical device alike, even with the recovery
          // banner and every card above it.
          body: Column(
            children: [
              Expanded(
                child: SafeArea(
                  bottom: false,
                  child: RefreshIndicator(
                    onRefresh: () async {
                      ref.invalidate(dashboardSnapshotProvider);
                      ref.invalidate(dashboardProvider);
                      ref.invalidate(recoverableSessionProvider);
                      await ref.read(
                        dashboardSnapshotProvider(session.userId).future,
                      );
                    },
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      // `max(20px, safe-area-top)` in the web cockpit, then
                      // 16px page margins. SafeArea already consumed the top.
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const _TopHeader(),
                          const SizedBox(height: 14),
                          _VehiclePill(userId: session.userId),
                          const SizedBox(height: 14),
                          _buildCrashRecoveryBanner(context, ref),
                          _SavingsCard(userId: session.userId),
                          const SizedBox(height: 14),
                          _ProgressCard(userId: session.userId),
                          const SizedBox(height: 14),
                          _buildComparisonModelCard(userId: session.userId),
                          const SizedBox(height: 14),
                          _buildTripCountCard(userId: session.userId),
                          // Breathing room so the last card never reads as cut
                          // off against the pinned CTA.
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              _buildStartTripBar(context, ref),
              const AppBottomNavBar(active: AppTab.home),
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

  /// `autoXAK` wordmark and the «Выйти» pill.
  ///
  /// The old `AppBar` carried a «Готов» sync badge and a history icon; the
  /// Figma header has neither. A sync badge appears only when the queue is
  /// actually non-empty, so a healthy app shows nothing extra.
  Widget _buildStartTripBar(BuildContext context, WidgetRef ref) {
    final recording = ref.watch(recordingSessionProvider);
    final label = recording.isRecording ? 'К поездке' : 'Начать поездку';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: LimeButton(
        label: label,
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

        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: SectionCard(
            radius: AppTheme.radiusMD,
            padding: const EdgeInsets.all(14),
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
          ),
        );
      },
    );
  }

  Widget _buildComparisonModelCard({required String userId}) {
    return _InfoCard(
      label: 'Модель сравнения',
      value: 'базовый лихач',
      valueStyle: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: AppTheme.colorTextPrimary,
      ),
    );
  }

  Widget _buildTripCountCard({required String userId}) {
    return _TripCountCard(userId: userId);
  }
}

// ────────────────────────────────────────────────────────────────
// Header
// ────────────────────────────────────────────────────────────────

class _TopHeader extends ConsumerWidget {
  const _TopHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(authProvider).asData?.value;
    return Row(
      children: [
        const Text(
          'autoXAK',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color: AppTheme.colorTextPrimary,
          ),
        ),
        const Spacer(),
        const _SyncQueueBadge(),
        if (session != null)
          _ExitButton(
            isGuest: session.isGuest,
            onTap: () async {
              if (!session.isGuest) {
                await ref.read(authProvider.notifier).logout();
              }
              if (context.mounted) context.go('/auth');
            },
          ),
      ],
    );
  }
}

/// Renders nothing while the queue is empty — the Figma header is clean.
class _SyncQueueBadge extends ConsumerWidget {
  const _SyncQueueBadge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(syncQueueCountProvider).asData?.value ?? 0;
    if (count == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppTheme.colorAccentLimeDim,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          'Офлайн: $count',
          style: const TextStyle(
            fontSize: 12,
            color: AppTheme.colorAccentLime,
          ),
        ),
      ),
    );
  }
}

class _ExitButton extends StatelessWidget {
  final bool isGuest;
  final VoidCallback onTap;

  const _ExitButton({required this.isGuest, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: isGuest ? 'Войти в аккаунт' : 'Выйти',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: AppTheme.colorBgCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.colorBorderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Выйти',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.colorTextPrimary,
                ),
              ),
              const SizedBox(width: 6),
              CustomPaint(
                size: const Size.square(15),
                painter: _LogoutGlyphPainter(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4` + arrow, the web's exit glyph.
class _LogoutGlyphPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = AppTheme.colorTextPrimary;
    canvas.drawPath(
      Path()
        ..moveTo(9, 21)
        ..lineTo(5, 21)
        ..arcToPoint(const Offset(3, 19), radius: const Radius.circular(2))
        ..lineTo(3, 5)
        ..arcToPoint(const Offset(5, 3), radius: const Radius.circular(2))
        ..lineTo(9, 3),
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(16, 17)
        ..lineTo(21, 12)
        ..lineTo(16, 7),
      stroke,
    );
    canvas.drawLine(const Offset(21, 12), const Offset(9, 12), stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ────────────────────────────────────────────────────────────────
// Cards
// ────────────────────────────────────────────────────────────────

/// A slim pill: the vehicle name on the right, lime «Изменить» after it.
class _VehiclePill extends ConsumerWidget {
  final String userId;
  const _VehiclePill({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicle = ref.watch(vehicleDisplayProvider(userId));
    final name = vehicle.asData?.value?.carName ?? 'Мой автомобиль';

    return GestureDetector(
      onTap: () => context.go('/garage'),
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: AppTheme.colorBgCard,
          borderRadius: BorderRadius.circular(AppTheme.radiusMD),
          border: Border.all(color: AppTheme.colorBorderCard),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: Text(
                name,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'Изменить',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: AppTheme.colorAccentLime,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// «Расчётная экономия» — the hero card.
class _SavingsCard extends ConsumerWidget {
  final String userId;
  const _SavingsCard({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(dashboardSnapshotProvider(userId));
    final data = snapshot.asData?.value;
    final savings = data?.totalSavingsRub;
    final trips = data?.totalTrips;
    final hasTrips = (trips ?? 0) > 0;

    return SectionCard(
      onTap: () => context.go('/history'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Expanded(
                child: Text(
                  'Расчётная экономия',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.colorTextPrimary,
                  ),
                ),
              ),
              WalletIcon(),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            savings == null ? '—' : formatCockpitSavings(savings),
            style: const TextStyle(
              fontSize: 46,
              height: 1.1,
              fontWeight: FontWeight.w700,
              letterSpacing: -1,
              fontFeatures: [FontFeature.tabularFigures()],
              color: AppTheme.colorAccentLime,
            ),
          ),
          const SizedBox(height: 20),
          // Only while there is genuinely nothing to report. Once trips exist
          // the card must not claim the figure is still coming.
          if (!hasTrips) ...[
            const Text(
              'Расчётная экономия появится после поездки',
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: AppTheme.colorTextSecondary,
              ),
            ),
            const SizedBox(height: 8),
          ],
          const Text(
            'Модельная оценка относительно базового лихача, а не начисление денег.',
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: AppTheme.colorTextSecondary,
            ),
          ),
          const SizedBox(height: 14),
          const Divider(
            height: 1,
            thickness: 1,
            color: AppTheme.colorBorderSubtle,
          ),
          const SizedBox(height: 14),
          const Row(
            children: [
              Expanded(
                child: Text(
                  'История поездок',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.colorAccentLime,
                  ),
                ),
              ),
              _NorthEastArrow(),
            ],
          ),
        ],
      ),
    );
  }
}

/// The lime `↗` that closes the savings card.
class _NorthEastArrow extends StatelessWidget {
  const _NorthEastArrow();

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(17),
    painter: _NorthEastArrowPainter(),
  );
}

class _NorthEastArrowPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = AppTheme.colorAccentLime;
    canvas.drawLine(const Offset(7, 17), const Offset(17, 7), stroke);
    canvas.drawPath(
      Path()
        ..moveTo(7, 7)
        ..lineTo(17, 7)
        ..lineTo(17, 17),
      stroke,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// «Мой прогресс» — the 7-day smoothness summary from `/progress`.
class _ProgressCard extends ConsumerWidget {
  final String userId;
  const _ProgressCard({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(dashboardProvider(userId));
    final snapshot = ref.watch(dashboardSnapshotProvider(userId)).asData?.value;
    final totalTrips = snapshot?.totalTrips ?? 0;

    return SectionCard(
      radius: AppTheme.radiusLG,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Мой прогресс',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: AppTheme.colorTextPrimary,
            ),
          ),
          const SizedBox(height: 10),
          ...progress.when(
            loading: () => [
              const SizedBox(
                height: 4,
                child: LinearProgressIndicator(minHeight: 4),
              ),
            ],
            error: (_, stackTrace) => [
              const Text(
                'Не удалось загрузить прогресс',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 8),
              _caption(totalTrips, null),
            ],
            data: (data) => _progressBody(data, totalTrips),
          ),
        ],
      ),
    );
  }

  List<Widget> _progressBody(ProgressSnapshot data, int totalTrips) {
    final average = data.average;
    final trips = data.tripCount ?? totalTrips;
    final delta = data.delta;
    // No trip at all in the window: there is nothing to score, so say so once
    // instead of printing a bare «—» above an empty caption.
    final hasTrips = trips > 0 || totalTrips > 0;

    if (!hasTrips) {
      return [
        const Text(
          'Недостаточно данных. Совершите поездку, чтобы увидеть прогресс.',
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(height: 8),
        _caption(totalTrips, null),
      ];
    }

    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            average == null ? '—' : formatDecimal(average),
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
              color: AppTheme.colorTextPrimary,
            ),
          ),
          const SizedBox(width: 4),
          const Text(
            '/ 100',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w400,
              color: AppTheme.colorTextSecondary,
            ),
          ),
          if (delta != null) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '${delta > 0 ? '+' : ''}${formatDecimal(delta)} пунктов',
                style: TextStyle(
                  fontSize: 12,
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
      _caption(totalTrips, delta),
    ];
  }

  /// The comparison line. It must not promise a comparison the server has not
  /// produced yet: with no prior-week baseline the copy says so explicitly.
  Widget _caption(int totalTrips, double? delta) {
    final String text;
    if (totalTrips == 0) {
      text = 'Среднее за последние 7 дней';
    } else if (delta == null) {
      text = 'Среднее за последние 7 дней; '
          'сравнение появится на следующей неделе';
    } else {
      text = 'Среднее за последние 7 дней; сравнение с предыдущими 7';
    }
    return Text(
      text,
      style: const TextStyle(
        fontSize: 13,
        height: 1.5,
        color: AppTheme.colorTextSecondary,
      ),
    );
  }
}

/// «Поездок в базе» — lifetime count, nothing else.
class _TripCountCard extends ConsumerWidget {
  final String userId;
  const _TripCountCard({required this.userId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(dashboardSnapshotProvider(userId));
    final trips = snapshot.asData?.value.totalTrips;

    return _InfoCard(
      label: 'Поездок в базе',
      value: trips == null ? '—' : '$trips',
      valueStyle: const TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        fontFeatures: [FontFeature.tabularFigures()],
        color: AppTheme.colorTextPrimary,
      ),
    );
  }
}

/// `info-card`: label above, value under it, no icon.
class _InfoCard extends StatelessWidget {
  final String label;
  final String value;
  final TextStyle valueStyle;

  const _InfoCard({
    required this.label,
    required this.value,
    required this.valueStyle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 13,
              color: AppTheme.colorTextSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(value, style: valueStyle),
        ],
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
