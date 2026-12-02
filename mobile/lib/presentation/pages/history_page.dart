import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../../providers/analytics_provider.dart';
import '../../domain/models/analytics_data.dart';
import '../widgets/theme.dart';

/// History page — trip list and analytics
class HistoryPage extends ConsumerStatefulWidget {
  const HistoryPage({super.key});

  @override
  ConsumerState<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends ConsumerState<HistoryPage> {
  int _timePeriod = 7; // 7 or 30 days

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
          body: _buildHistoryView(context, session.userId),
        );
      },
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        body: Center(child: Text('Не удалось загрузить данные')),
      ),
    );
  }

  Widget _buildHistoryView(BuildContext context, String userId) {
    final analyticsState = ref.watch(analyticsProvider(userId));

    return analyticsState.when(
      data: (analytics) {
        return SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSavingsCard(analytics),
                const SizedBox(height: 16),
                _buildTimePeriodToggle(),
                const SizedBox(height: 16),
                _buildProgressChart(),
                const SizedBox(height: 16),
                _buildOfflineQueueBanner(analytics),
                const SizedBox(height: 16),
                const Text(
                  'Расчетная экономия по поездкам',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                _buildTripList(context, analytics),
              ],
            ),
          ),
        );
      },
      loading: () =>
          const Center(child: CircularProgressIndicator()),
      error: (error, _) =>
          Center(child: Text('Не удалось загрузить данные')),
    );
  }

  Widget _buildSavingsCard(AnalyticsData analytics) {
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
            'Всего сбережено',
            style: TextStyle(
              fontSize: 12,
              color: AppTheme.colorTextSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${analytics.totalSavings.toStringAsFixed(2)} ₽',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '${analytics.totalTrips} поездок',
                style: const TextStyle(
                  fontSize: 14,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTimePeriodToggle() {
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _timePeriod = 7),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: _timePeriod == 7
                    ? AppTheme.colorAccentLime
                    : AppTheme.colorBgCard,
                borderRadius:
                    BorderRadius.circular(AppTheme.radiusMD),
                border: Border.all(
                  color: _timePeriod == 7
                      ? AppTheme.colorAccentLime
                      : AppTheme.colorBorderCard,
                ),
              ),
              child: Text(
                '7 дней',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _timePeriod == 7
                      ? AppTheme.colorBgRoot
                      : AppTheme.colorTextPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _timePeriod = 30),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: _timePeriod == 30
                    ? AppTheme.colorAccentLime
                    : AppTheme.colorBgCard,
                borderRadius:
                    BorderRadius.circular(AppTheme.radiusMD),
                border: Border.all(
                  color: _timePeriod == 30
                      ? AppTheme.colorAccentLime
                      : AppTheme.colorBorderCard,
                ),
              ),
              child: Text(
                '30 дней',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _timePeriod == 30
                      ? AppTheme.colorBgRoot
                      : AppTheme.colorTextPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProgressChart() {
    return Container(
      height: 180,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: Center(
        child: Text(
          'График прогресса\n$_timePeriod дней',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            color: AppTheme.colorTextSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildOfflineQueueBanner(AnalyticsData analytics) {
    if (analytics.offlineQueueCount == 0) {
      return const SizedBox();
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.colorAccentYellow.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(
            color: AppTheme.colorAccentYellow.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off,
              color: AppTheme.colorAccentYellow, size: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Ожидают синхронизации: ${analytics.offlineQueueCount}',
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

  Widget _buildTripList(BuildContext context, AnalyticsData analytics) {
    if (analytics.trips.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Text(
            'Поездок пока нет',
            style: TextStyle(color: AppTheme.colorTextSecondary),
          ),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: analytics.trips.length,
      separatorBuilder: (context, index) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final trip = analytics.trips[index];
        return _buildTripRow(context, trip);
      },
    );
  }

  Widget _buildTripRow(BuildContext context, TripSummary trip) {
    final dateStr = '${trip.date.month}/${trip.date.day}';

    return GestureDetector(
      onTap: () => _showTripDetails(context, trip),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.colorBgCard,
          borderRadius: BorderRadius.circular(AppTheme.radiusMD),
          border: Border.all(color: AppTheme.colorBorderCard),
        ),
        child: Row(
          children: [
            Icon(
              Icons.directions_car,
              color: trip.syncStatus == 'synced'
                  ? AppTheme.colorAccentGreen
                  : AppTheme.colorAccentYellow,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '+${trip.savings.toStringAsFixed(2)} ₽',
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    dateStr,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.colorTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => _showTripDetails(context, trip),
              child: const Text('Подробнее'),
            ),
          ],
        ),
      ),
    );
  }

  void _showTripDetails(BuildContext context, TripSummary trip) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.colorBgRoot,
      builder: (context) {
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
                const SizedBox(height: 16),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 1.1,
                  children: [
                    _buildDetailCell('Резкие старты', '${trip.harshStarts}'),
                    _buildDetailCell('Резкие торможения', '${trip.harshBrakes}'),
                    _buildDetailCell('Простой',
                        '${trip.idleSeconds ~/ 60} мин'),
                    _buildDetailCell('Удары', '${trip.bumpCount}'),
                    _buildDetailCell('Расстояние',
                        '${trip.distanceKm.toStringAsFixed(1)} км'),
                    _buildDetailCell('Длительность',
                        '${trip.durationSeconds ~/ 60} мин'),
                  ],
                ),
                const SizedBox(height: 16),
                _buildDetailSmoothness(trip.smoothnessScore),
                const SizedBox(height: 16),
                if (trip.syncStatus != 'synced') ...[
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () {},
                          child: const Text('Повторить синхронизацию'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {},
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

  Widget _buildDetailSmoothness(double score) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Плавность'),
            Text('${score.toStringAsFixed(0)}/100'),
          ],
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: score / 100.0,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
        ),
      ],
    );
  }
}
