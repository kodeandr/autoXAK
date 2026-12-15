import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../domain/models/dashboard_snapshot.dart';
import '../../domain/models/history_data.dart';
import '../../providers/analytics_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/dashboard_provider.dart';
import '../../providers/sync_provider.dart';
import '../widgets/progress_chart_card.dart';
import '../widgets/theme.dart';
import 'dashboard_page.dart' show formatDecimal, formatRubles;

/// Copy shown wherever a metric could not be confirmed by the server.
const String kHistoryNoData = 'нет данных';

/// History page — merged server + local trips and the real progress chart.
class HistoryPage extends ConsumerStatefulWidget {
  const HistoryPage({super.key});

  @override
  ConsumerState<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends ConsumerState<HistoryPage> {
  int _timePeriod = 7; // 7 or 30 days
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);

    return authState.when(
      data: (session) {
        if (session == null) return const SizedBox();

        return Scaffold(
          backgroundColor: AppTheme.colorBgRoot,
          appBar: AppBar(
            title: const Text('История поездок'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => context.pop(),
            ),
          ),
          body: RefreshIndicator(
            onRefresh: () => _refreshAll(session.userId),
            child: _buildHistoryView(session.userId),
          ),
        );
      },
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => const Scaffold(
        body: Center(child: Text('Не удалось загрузить данные')),
      ),
    );
  }

  Future<void> _refreshAll(String userId) async {
    refreshHistoryProviders(ref);
    ref.invalidate(historyProvider(userId));
    // Await the rebuilt future so the pull-to-refresh spinner is not a no-op.
    try {
      await ref.read(historyProvider(userId).future);
    } catch (_) {
      // The error is rendered by the provider itself.
    }
  }

  Widget _buildHistoryView(String userId) {
    final history = ref.watch(historyProvider(userId));
    final period = ref.watch(analyticsPeriodProvider((userId, _timePeriod)));
    final progress = ref.watch(progressPointsProvider((userId, _timePeriod)));

    return history.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          SizedBox(height: 80),
          Center(child: Text('Не удалось загрузить данные')),
        ],
      ),
      data: (load) {
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildSavingsCard(userId, load, period.asData?.value),
            const SizedBox(height: 16),
            _buildTimePeriodToggle(userId),
            const SizedBox(height: 16),
            ProgressChartCard(
              days: _timePeriod,
              // `null` means "still loading"; a failed call renders the
              // explicit empty state instead of an empty frame.
              snapshot: progress.hasValue
                  ? progress.requireValue
                  : progress.hasError
                  ? const ProgressSnapshot(days: 7)
                  : null,
              failed: progress.hasError,
            ),
            const SizedBox(height: 16),
            _buildOfflineQueueBanner(load),
            const SizedBox(height: 16),
            const Text(
              'Расчетная экономия по поездкам',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            _buildTripList(userId, load),
          ],
        );
      },
    );
  }

  // ── period summary ────────────────────────────────────────────

  Widget _buildSavingsCard(
    String userId,
    HistoryLoad load,
    PeriodAnalytics? period,
  ) {
    final dashboard = ref.watch(dashboardSnapshotProvider(userId)).asData?.value;
    // Period first (it is scoped to the selected toggle), then the lifetime
    // dashboard figure. Neither is a zero substitute for a missing value.
    final savings =
        period?.summary.totalSavingsRub ?? dashboard?.totalSavingsRub;
    final trips =
        period?.summary.totalTrips ??
        (load.serverAvailable ? load.trips.where((t) => t.isSynced).length : null);
    final distance = period?.summary.totalDistanceKm;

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
          Text(
            'Всего сбережено · $_timePeriod дней',
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.colorTextSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                savings == null ? kHistoryNoData : formatRubles(savings),
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                trips == null ? 'Поездок: $kHistoryNoData' : '$trips поездок',
                style: const TextStyle(
                  fontSize: 14,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
            ],
          ),
          if (distance != null) ...[
            const SizedBox(height: 6),
            Text(
              'Пробег: ${formatDecimal(distance)} км',
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.colorTextSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── 7 / 30 day toggle ─────────────────────────────────────────

  Widget _buildTimePeriodToggle(String userId) {
    Widget segment(int days, String label) {
      final selected = _timePeriod == days;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _timePeriod = days),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: selected ? AppTheme.colorAccentLime : AppTheme.colorBgCard,
              borderRadius: BorderRadius.circular(AppTheme.radiusMD),
              border: Border.all(
                color: selected
                    ? AppTheme.colorAccentLime
                    : AppTheme.colorBorderCard,
              ),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: selected
                    ? AppTheme.colorBgRoot
                    : AppTheme.colorTextPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        segment(7, '7 дней'),
        const SizedBox(width: 10),
        segment(30, '30 дней'),
      ],
    );
  }

  // ── offline queue banner ──────────────────────────────────────

  Widget _buildOfflineQueueBanner(HistoryLoad load) {
    final queued = load.trips.where((trip) => trip.isQueued).length;
    if (queued == 0) return const SizedBox();

    final failed = load.trips.where((trip) => trip.isFailed).length;
    final text = failed > 0
        ? 'Ожидают синхронизации: $queued · ошибок отправки: $failed'
        : 'Ожидают синхронизации: $queued';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.colorAccentYellow.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(
          color: AppTheme.colorAccentYellow.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.cloud_off,
            color: AppTheme.colorAccentYellow,
            size: 16,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.colorTextSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── trip list ─────────────────────────────────────────────────

  Widget _buildTripList(String userId, HistoryLoad load) {
    if (load.trips.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Text(
            load.serverAvailable
                ? 'Поездок пока нет'
                : 'Сервер недоступен — ${load.serverError ?? kHistoryNoData}',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppTheme.colorTextSecondary),
          ),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: load.trips.length,
      separatorBuilder: (context, index) => const SizedBox(height: 10),
      itemBuilder: (context, index) =>
          _buildTripRow(userId, load.trips[index]),
    );
  }

  Widget _buildTripRow(String userId, HistoryTrip trip) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(
          color: trip.isFailed
              ? AppTheme.colorAccentRed.withValues(alpha: 0.4)
              : AppTheme.colorBorderCard,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                trip.isSynced
                    ? Icons.directions_car
                    : trip.isFailed
                    ? Icons.error_outline
                    : Icons.cloud_upload_outlined,
                color: trip.isSynced
                    ? AppTheme.colorAccentGreen
                    : trip.isFailed
                    ? AppTheme.colorAccentRed
                    : AppTheme.colorAccentYellow,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trip.savingsRub == null
                          ? kHistoryNoData
                          : formatRubles(trip.savingsRub!),
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _rowSubtitle(trip),
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.colorTextSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              _buildStatusBadge(trip),
            ],
          ),
          if (trip.isFailed && trip.lastError != null) ...[
            const SizedBox(height: 8),
            Text(
              trip.lastError!,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.colorAccentRed,
              ),
            ),
          ],
          if (trip.isQueued) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _retry(userId, trip.sessionId),
                    child: const Text('Повторить отправку'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextButton(
                    onPressed: _busy
                        ? null
                        : () => _delete(userId, trip.sessionId),
                    child: const Text('Удалить'),
                  ),
                ),
              ],
            ),
          ] else ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _showTripDetails(userId, trip),
                child: const Text('Подробнее'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _rowSubtitle(HistoryTrip trip) {
    final parts = <String>[];
    final date = trip.createdAt;
    if (date != null) {
      final local = date.toLocal();
      parts.add(
        '${local.day.toString().padLeft(2, '0')}.'
        '${local.month.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}',
      );
    }
    if (trip.distanceKm != null) {
      parts.add('${formatDecimal(trip.distanceKm!)} км');
    }
    if (trip.durationSeconds != null) {
      parts.add(_durationLabel(trip.durationSeconds!));
    }
    return parts.isEmpty ? kHistoryNoData : parts.join(' · ');
  }

  Widget _buildStatusBadge(HistoryTrip trip) {
    if (trip.isSynced) return const SizedBox.shrink();
    final failed = trip.isFailed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: (failed ? AppTheme.colorAccentRed : AppTheme.colorAccentYellow)
            .withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        failed ? 'Ошибка отправки' : 'Ожидает отправки',
        style: TextStyle(
          fontSize: 11,
          color: failed ? AppTheme.colorAccentRed : AppTheme.colorAccentYellow,
        ),
      ),
    );
  }

  // ── actions ───────────────────────────────────────────────────

  Future<void> _retry(String userId, String sessionId) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(retryQueuedTripProvider)(ref, sessionId);
      refreshHistoryProviders(ref);
      ref.invalidate(historyProvider(userId));
      ref.invalidate(dashboardSnapshotProvider(userId));
      ref.invalidate(dashboardProvider(userId));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(String userId, String sessionId) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(deleteQueuedTripProvider)(ref, sessionId);
      refreshHistoryProviders(ref);
      ref.invalidate(historyProvider(userId));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showTripDetails(String userId, HistoryTrip trip) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.colorBgRoot,
      builder: (context) {
        final date = trip.createdAt?.toLocal();
        return Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Детали поездки',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                if (date != null)
                  Text(
                    '${date.day.toString().padLeft(2, '0')}.'
                    '${date.month.toString().padLeft(2, '0')}.'
                    '${date.year} '
                    '${date.hour.toString().padLeft(2, '0')}:'
                    '${date.minute.toString().padLeft(2, '0')}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.colorTextSecondary,
                    ),
                  ),
                const SizedBox(height: 16),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 1.1,
                  children: [
                    _buildDetailCell(
                      'Резкие старты',
                      _intLabel(trip.harshAccelCount),
                    ),
                    _buildDetailCell(
                      'Резкие торможения',
                      _intLabel(trip.harshBrakeCount),
                    ),
                    _buildDetailCell('Простой', _idleLabel(trip)),
                    _buildDetailCell('Удары', _intLabel(trip.roadAnomaliesCount)),
                    _buildDetailCell(
                      'Расстояние',
                      trip.distanceKm == null
                          ? kHistoryNoData
                          : '${formatDecimal(trip.distanceKm!)} км',
                    ),
                    _buildDetailCell(
                      'Длительность',
                      trip.durationSeconds == null
                          ? kHistoryNoData
                          : _durationLabel(trip.durationSeconds!),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _buildDetailSmoothness(trip),
                const SizedBox(height: 16),
                if (trip.isQueued) ...[
                  if (trip.isFailed && trip.lastError != null) ...[
                    Text(
                      trip.lastError!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.colorAccentRed,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () {
                            Navigator.pop(context);
                            _retry(userId, trip.sessionId);
                          },
                          child: const Text('Повторить отправку'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            Navigator.pop(context);
                            _delete(userId, trip.sessionId);
                          },
                          child: const Text('Удалить'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  String _intLabel(int? value) {
    if (value == null) return kHistoryNoData;
    return '$value';
  }

  String _idleLabel(HistoryTrip trip) {
    if (trip.idleMinutes != null) return '${trip.idleMinutes} мин';
    final ratio = trip.idleRatio;
    final duration = trip.durationSeconds;
    if (ratio == null || duration == null) return kHistoryNoData;
    return '${(ratio * duration / 60).round()} мин';
  }

  Widget _buildDetailCell(String label, String value) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              fontSize: 9,
              color: AppTheme.colorTextSecondary,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildDetailSmoothness(HistoryTrip trip) {
    final score = trip.smoothScore;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Плавность'),
            Text(score == null ? '$kHistoryNoData / 100' : '$score / 100'),
          ],
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: score == null ? 0 : (score / 100).clamp(0.0, 1.0),
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
        ),
      ],
    );
  }
}

/// `61 200 sec` → `17 ч 00 мин`.
String _durationLabel(double seconds) {
  final total = seconds.round();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  return '$hours ч ${minutes.toString().padLeft(2, '0')} мин';
}
