import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../env.dart';
import '../../providers/recording_provider.dart';
import '../widgets/swipe_to_stop_rail.dart';
import '../widgets/theme.dart';

/// Presentation only: the recording controller owns the session and sensors.
/// Entering (or rebuilding) this page must never start a second recording.
class ActiveTripHudPage extends ConsumerStatefulWidget {
  const ActiveTripHudPage({super.key});

  @override
  ConsumerState<ActiveTripHudPage> createState() => _ActiveTripHudPageState();
}

class _ActiveTripHudPageState extends ConsumerState<ActiveTripHudPage> {
  String? _localError;
  bool _simulating = false;

  Future<void> _stopTrip() async {
    setState(() => _localError = null);
    try {
      final sessionId = await ref
          .read(recordingSessionProvider.notifier)
          .stopTrip();
      if (!mounted) return;
      if (sessionId == null || sessionId.isEmpty) {
        final error = ref.read(recordingSessionProvider).error;
        throw StateError(
          error ?? 'Не удалось завершить поездку. Повторите свайп.',
        );
      }
      context.go('/trip_summary', extra: sessionId);
    } catch (_) {
      if (mounted) {
        setState(() {
          _localError =
              ref.read(recordingSessionProvider).error ??
              'Не удалось завершить поездку. Повторите свайп.';
        });
      }
      // The rail needs the failure too, so it can unlock and animate back.
      rethrow;
    }
  }

  Future<void> _simulateBump() async {
    if (_simulating) return;
    setState(() {
      _simulating = true;
      _localError = null;
    });
    try {
      await ref.read(recordingSessionProvider.notifier).simulateBump();
    } catch (_) {
      if (mounted) {
        setState(() => _localError = 'Не удалось отправить тестовое событие.');
      }
    } finally {
      if (mounted) setState(() => _simulating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final recording = ref.watch(recordingSessionProvider);
    final metrics = recording.metrics;
    final error = _localError ?? recording.error;

    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.pageMargin),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildTopBlock(recording),
                      const SizedBox(height: 20),
                      _buildSavingsBlock(metrics),
                      const SizedBox(height: 20),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildLiveMetrics(metrics),
                          if (error != null) ...[
                            const SizedBox(height: 10),
                            _buildError(error),
                          ],
                          if (AppEnvironment.enableDemoSimulator) ...[
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed:
                                  recording.isRecording &&
                                      !recording.isBusy &&
                                      !_simulating
                                  ? _simulateBump
                                  : null,
                              icon: const Icon(
                                Icons.science_outlined,
                                size: 18,
                              ),
                              label: const Text('Тест: неровность'),
                            ),
                          ],
                          const SizedBox(height: 10),
                          // Enabled while collecting, and again after a failed
                          // save so the swipe is the retry. Sensors are
                          // already off in that state, so the label says so.
                          SwipeToStopRail(
                            enabled:
                                (recording.isRecording ||
                                    recording.phase ==
                                        RecordingPhase.saveFailed) &&
                                !recording.isBusy,
                            idleLabel:
                                recording.phase == RecordingPhase.saveFailed
                                ? 'Свайп, чтобы повторить сохранение'
                                : null,
                            onStop: _stopTrip,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBlock(RecordingState recording) {
    final metrics = recording.metrics;
    final minutes = (metrics.elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (metrics.elapsedSeconds % 60).toString().padLeft(2, '0');
    // Never claim the sensors are still recording after they stopped: a
    // failed save is its own state, and the driver needs to know the trip is
    // safe on the device rather than still being captured.
    final status = switch (recording.phase) {
      RecordingPhase.saveFailed => 'Запись остановлена. Поездка не сохранена — повторите',
      RecordingPhase.stopping => 'Обработка поездки…',
      RecordingPhase.collecting => 'Поездка активна',
      RecordingPhase.idle => 'Нет активной поездки',
    };
    final statusColor = switch (recording.phase) {
      RecordingPhase.collecting => AppTheme.colorAccentGreen,
      RecordingPhase.saveFailed => AppTheme.colorAccentRed,
      _ => AppTheme.colorTextSecondary,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('$minutes:$seconds', style: AppTheme.tripTimerStyle),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            Icon(Icons.circle, size: 7, color: statusColor),
            Text(
              status,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: statusColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: AppTheme.colorBgCard,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.colorBorderCard),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                size: 18,
                color: AppTheme.colorTextSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  metrics.gpsLocked ? 'GPS\nподключен' : 'GPS\nпоиск…',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Влияет на точность итога',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: AppTheme.colorTextSecondary),
        ),
      ],
    );
  }

  Widget _buildSavingsBlock(TripMetrics metrics) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Text(
            'Расчетная экономия',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: AppTheme.colorTextSecondary),
          ),
          SizedBox(height: 8),
          // No locally invented economy: the server calculates the trip result.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${metrics.estimatedSavingsRub.toStringAsFixed(2)} ₽',
              style: AppTheme.tripSavingsStyle,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'Оценка ожидает расчета на сервере',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: AppTheme.colorTextSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveMetrics(TripMetrics metrics) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _buildMetricCell(
            icon: Icons.route_outlined,
            label: 'Дистанция',
            value: '${metrics.distanceKm.toStringAsFixed(2)} км',
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildMetricCell(
            icon: Icons.show_chart,
            label: 'Неровности',
            value: '${metrics.bumpCount}',
          ),
        ),
      ],
    );
  }

  Widget _buildMetricCell({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Icon(icon, size: 18, color: AppTheme.colorTextSecondary),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: AppTheme.tripMetricStyle),
          ),
          const SizedBox(height: 6),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }

  Widget _buildError(String message) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.colorBgCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.colorBorderCard),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.error_outline,
              size: 18,
              color: AppTheme.colorAccentRed,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
