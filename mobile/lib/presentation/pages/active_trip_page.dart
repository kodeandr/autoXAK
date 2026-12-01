import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../env.dart';
import '../widgets/theme.dart';

/// Harsh event types
enum HarshEvent { start, brake, bump }

/// Live trip metrics state
class TripMetrics {
  final int elapsedSeconds;
  final double distanceKm;
  final double estimatedSavingsRub;
  final int bumpCount;
  final double smoothnessScore;
  final bool gpsLocked;
  final bool internetOnline;
  final HarshEvent? lastHarshEvent;

  const TripMetrics({
    required this.elapsedSeconds,
    required this.distanceKm,
    required this.estimatedSavingsRub,
    required this.bumpCount,
    required this.smoothnessScore,
    required this.gpsLocked,
    required this.internetOnline,
    this.lastHarshEvent,
  });

  TripMetrics copyWith({
    int? elapsedSeconds,
    double? distanceKm,
    double? estimatedSavingsRub,
    int? bumpCount,
    double? smoothnessScore,
    bool? gpsLocked,
    bool? internetOnline,
    HarshEvent? lastHarshEvent,
  }) {
    return TripMetrics(
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      distanceKm: distanceKm ?? this.distanceKm,
      estimatedSavingsRub: estimatedSavingsRub ?? this.estimatedSavingsRub,
      bumpCount: bumpCount ?? this.bumpCount,
      smoothnessScore: smoothnessScore ?? this.smoothnessScore,
      gpsLocked: gpsLocked ?? this.gpsLocked,
      internetOnline: internetOnline ?? this.internetOnline,
      lastHarshEvent: lastHarshEvent ?? this.lastHarshEvent,
    );
  }
}

class TripMetricsNotifier extends Notifier<TripMetrics> {
  Timer? _ticker;

  @override
  TripMetrics build() {
    ref.onDispose(() => _ticker?.cancel());
    return const TripMetrics(
      elapsedSeconds: 0,
      distanceKm: 0.0,
      estimatedSavingsRub: 0.0,
      bumpCount: 0,
      smoothnessScore: 100.0,
      gpsLocked: false,
      internetOnline: true,
    );
  }

  void start() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      state = state.copyWith(
        elapsedSeconds: state.elapsedSeconds + 1,
        distanceKm: state.distanceKm + 0.003,
        estimatedSavingsRub: state.estimatedSavingsRub + 0.08,
        gpsLocked: true,
      );
    });
  }

  void stop() {
    _ticker?.cancel();
  }

  void recordHarshEvent(HarshEvent event) {
    state = state.copyWith(
      smoothnessScore: (state.smoothnessScore - 5).clamp(0.0, 100.0),
      bumpCount: event == HarshEvent.bump ? state.bumpCount + 1 : state.bumpCount,
      lastHarshEvent: event,
    );
  }

  void setGpsLocked(bool locked) {
    state = state.copyWith(gpsLocked: locked);
  }

  void setInternetOnline(bool online) {
    state = state.copyWith(internetOnline: online);
  }
}

final tripMetricsProvider = NotifierProvider<TripMetricsNotifier, TripMetrics>(
  TripMetricsNotifier.new,
);

/// OLED Safety Cockpit HUD for active trips
class ActiveTripHudPage extends ConsumerStatefulWidget {
  const ActiveTripHudPage({super.key});

  @override
  ConsumerState<ActiveTripHudPage> createState() =>
      _ActiveTripHudPageState();
}

class _ActiveTripHudPageState extends ConsumerState<ActiveTripHudPage> {
  // Swipe-to-stop state
  double _swipeDx = 0.0;
  bool _swipeCompleted = false;
  static const double _swipeThreshold = 0.75;
  static const double _swipeTrackWidth = 300.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(tripMetricsProvider.notifier).start();
      }
    });
  }

  @override
  void dispose() {
    // Don't use ref in dispose — the context is already dead
    // The timer will be cleaned up by the Notifier's onDispose
    super.dispose();
  }

  void _onStopTrip() {
    ref.read(tripMetricsProvider.notifier).stop();
    context.go('/trip_summary');
  }

  Color _borderGlowColor(TripMetrics metrics) {
    if (metrics.lastHarshEvent == HarshEvent.brake) {
      return AppTheme.colorAccentRed;
    }
    if (metrics.smoothnessScore < 60) {
      return AppTheme.colorAccentYellow;
    }
    return AppTheme.colorAccentGreen;
  }

  @override
  Widget build(BuildContext context) {
    final metrics = ref.watch(tripMetricsProvider);
    final glowColor = _borderGlowColor(metrics);

    return Scaffold(
      backgroundColor: AppTheme.colorBgOLED,
      body: SafeArea(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          decoration: BoxDecoration(
            border: Border.all(color: glowColor.withValues(alpha: 0.5), width: 1.5),
          ),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _buildTimerBlock(metrics),
                        const SizedBox(height: 24),
                        _buildSensorPills(metrics),
                        const SizedBox(height: 24),
                        _buildSavingsBlock(metrics),
                        const SizedBox(height: 24),
                        _buildLiveMetrics(metrics),
                        if (AppEnvironment.enableDemoSimulator) ...[
                          const SizedBox(height: 24),
                          _buildDemoSimulatorPanel(ref),
                        ],
                        const SizedBox(height: 32),
                      ],
                    ),
                  ),
                ),
              ),
              _buildSwipeToStopRail(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTimerBlock(TripMetrics metrics) {
    final minutes =
        (metrics.elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (metrics.elapsedSeconds % 60).toString().padLeft(2, '0');

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: AppTheme.colorAccentGreen.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
                color: AppTheme.colorAccentGreen.withValues(alpha: 0.4)),
          ),
          child: const Text(
            'Поездка активна',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.colorAccentGreen,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '$minutes:$seconds',
          style: const TextStyle(
            fontSize: 72,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
            color: AppTheme.colorTextPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildSensorPills(TripMetrics metrics) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _buildSensorPill(
          icon: Icons.gps_fixed,
          label: metrics.gpsLocked ? 'GPS: ОК' : 'GPS: Поиск',
          color: metrics.gpsLocked
              ? AppTheme.colorAccentGreen
              : AppTheme.colorAccentYellow,
        ),
        const SizedBox(width: 10),
        _buildSensorPill(
          icon: Icons.signal_cellular_alt,
          label: metrics.internetOnline ? 'Онлайн' : 'Офлайн',
          color: metrics.internetOnline
              ? AppTheme.colorAccentGreen
              : AppTheme.colorAccentYellow,
        ),
      ],
    );
  }

  Widget _buildSensorPill({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 14),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSavingsBlock(TripMetrics metrics) {
    return Column(
      children: [
        const Text(
          'Расчетная экономия',
          style: TextStyle(
            fontSize: 14,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${metrics.estimatedSavingsRub.toStringAsFixed(2)} ₽',
          style: const TextStyle(
            fontSize: 52,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
            color: AppTheme.colorAccentGreen,
          ),
        ),
      ],
    );
  }

  Widget _buildLiveMetrics(TripMetrics metrics) {
    return Row(
      children: [
        Expanded(
          child: _buildMetricCell(
            label: 'Расстояние',
            value: '${metrics.distanceKm.toStringAsFixed(2)} км',
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildMetricCell(
            label: 'Удары',
            value: '${metrics.bumpCount}',
          ),
        ),
      ],
    );
  }

  Widget _buildMetricCell({
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0A),
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(
            color: AppTheme.colorBorderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.colorTextSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDemoSimulatorPanel(WidgetRef ref) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.colorAccentYellow.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(
            color: AppTheme.colorAccentYellow.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Dev Simulator',
            style: TextStyle(
              fontSize: 12,
              color: AppTheme.colorAccentYellow,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _buildSimButton(
                label: 'Harsh Start',
                onTap: () => ref
                    .read(tripMetricsProvider.notifier)
                    .recordHarshEvent(HarshEvent.start),
              ),
              const SizedBox(width: 8),
              _buildSimButton(
                label: 'Harsh Brake',
                onTap: () => ref
                    .read(tripMetricsProvider.notifier)
                    .recordHarshEvent(HarshEvent.brake),
              ),
              const SizedBox(width: 8),
              _buildSimButton(
                label: 'Bump',
                onTap: () => ref
                    .read(tripMetricsProvider.notifier)
                    .recordHarshEvent(HarshEvent.bump),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSimButton({
    required String label,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.colorAccentYellow.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                color: AppTheme.colorAccentYellow,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSwipeToStopRail() {
    final progress = (_swipeDx / _swipeTrackWidth).clamp(0.0, 1.0);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      color: const Color(0xFF0A0A0A),
      child: GestureDetector(
        onHorizontalDragUpdate: (details) {
          if (_swipeCompleted) return;
          setState(() {
            _swipeDx = (_swipeDx + details.delta.dx).clamp(0.0, _swipeTrackWidth);
          });
        },
        onHorizontalDragEnd: (details) {
          if (_swipeCompleted) return;
          if (progress >= _swipeThreshold) {
            setState(() => _swipeCompleted = true);
            _onStopTrip();
          } else {
            setState(() => _swipeDx = 0.0);
          }
        },
        child: Container(
          height: 56,
          decoration: BoxDecoration(
            color: AppTheme.colorBgCard,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Stack(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 50),
                width: 56 + (_swipeTrackWidth * progress),
                decoration: BoxDecoration(
                  color: AppTheme.colorAccentRed.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              Positioned(
                left: _swipeDx,
                top: 0,
                bottom: 0,
                child: Container(
                  width: 56,
                  decoration: BoxDecoration(
                    color: AppTheme.colorAccentRed,
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: const Icon(
                    Icons.stop,
                    color: Colors.white,
                  ),
                ),
              ),
              Positioned.fill(
                child: Center(
                  child: Text(
                    progress < 0.3 ? 'Проведите для остановки →' : 'Отпустите для остановки',
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.white.withValues(alpha: 0.6),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
