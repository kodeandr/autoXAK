import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'active_trip_page.dart';
import '../widgets/theme.dart';

/// Post-trip summary modal
class TripSummaryPage extends ConsumerWidget {
  const TripSummaryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Pull final metrics from the trip notifier
    final metrics = ref.read(tripMetricsProvider);
    final isOffline = !metrics.internetOnline;
    final savings = metrics.estimatedSavingsRub;
    final durationMin = metrics.elapsedSeconds ~/ 60;
    final durationSec = metrics.elapsedSeconds % 60;

    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      appBar: AppBar(
        title: const Text('Поездка завершена'),
        automaticallyImplyLeading: false,
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 20),
              _buildTrophyBadge(isOffline, savings),
              const SizedBox(height: 24),
              if (isOffline) _buildOfflineBanner(),
              const SizedBox(height: 20),
              _buildStatsGrid(context, metrics, durationMin, durationSec),
              const SizedBox(height: 20),
              _buildSmoothnessBar(metrics.smoothnessScore),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => context.go('/'),
                  child: const Text('Забрать в копилку'),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrophyBadge(bool isOffline, double savings) {
    return Column(
      children: [
        Container(
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            color: isOffline
                ? AppTheme.colorAccentYellow.withValues(alpha: 0.1)
                : AppTheme.colorAccentGreen.withValues(alpha: 0.1),
            shape: BoxShape.circle,
            border: Border.all(
              color: isOffline
                  ? AppTheme.colorAccentYellow.withValues(alpha: 0.4)
                  : AppTheme.colorAccentGreen.withValues(alpha: 0.4),
              width: 1.5,
            ),
          ),
          child: Icon(
            isOffline ? Icons.sync_problem : Icons.emoji_events,
            size: 40,
            color: isOffline
                ? AppTheme.colorAccentYellow
                : AppTheme.colorAccentGreen,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          isOffline ? 'Ожидает синхронизации' : 'Выгода сохранена',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: isOffline
                ? AppTheme.colorAccentYellow
                : AppTheme.colorAccentGreen,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${savings.toStringAsFixed(2)} ₽',
          style: const TextStyle(
            fontSize: 44,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
            color: AppTheme.colorTextPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildOfflineBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.colorAccentYellow.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(
            color: AppTheme.colorAccentYellow.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off,
              color: AppTheme.colorAccentYellow, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Нет подключения. Данные сохранены и будут синхронизированы автоматически.',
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

  Widget _buildStatsGrid(BuildContext context, TripMetrics metrics,
      int durationMin, int durationSec) {
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.2,
      children: [
        _buildStatCell('Резкие\nстарты', '0'),
        _buildStatCell('Резкие\nторможения', '0'),
        _buildStatCell('Простой', '0 мин'),
        _buildStatCell('Удары', '${metrics.bumpCount}'),
        _buildStatCell('Расстояние',
            '${metrics.distanceKm.toStringAsFixed(2)} км'),
        _buildStatCell('Длительность',
            '$durationMin:${durationSec.toString().padLeft(2, '0')}'),
      ],
    );
  }

  Widget _buildStatCell(String label, String value) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              color: AppTheme.colorTextSecondary,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildSmoothnessBar(double score) {
    final clampedScore = score.clamp(0.0, 100.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Плавность',
              style: TextStyle(
                fontSize: 14,
                color: AppTheme.colorTextSecondary,
              ),
            ),
            Text(
              '${clampedScore.toStringAsFixed(0)}/100',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: clampedScore / 100.0,
          backgroundColor: AppTheme.colorBgElevated,
          color: clampedScore >= 80
              ? AppTheme.colorAccentGreen
              : clampedScore >= 50
                  ? AppTheme.colorAccentYellow
                  : AppTheme.colorAccentRed,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
        ),
      ],
    );
  }
}
