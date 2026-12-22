import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../env.dart';
import '../../infrastructure/native/display_bridge.dart';
import '../../providers/recording_provider.dart';
import '../../providers/sync_provider.dart';
import '../widgets/figma_kit.dart';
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

  /// The hardware corner radii, once the platform has answered. `null` until
  /// then, so the perimeter starts on the view-based fallback rather than
  /// flashing a square border first.
  ScreenCornerRadii? _hardwareRadii;

  @override
  void initState() {
    super.initState();
    _loadCornerRadii();
  }

  Future<void> _loadCornerRadii() async {
    final radii = await DisplayBridge.getScreenCornerRadii();
    if (!mounted) return;
    setState(() => _hardwareRadii = radii);
  }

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

  /// The perimeter colour mirrors *driving* smoothness.
  ///
  /// Z-Veto: road bumps are the road's doing, never the driver's, so the live
  /// bump counter must not turn the perimeter yellow or red. The HUD keeps the
  /// calm green until the server's own harsh-manoeuvre verdict arrives on the
  /// summary screen.
  Color _glowColor(TripMetrics metrics) => AppTheme.colorAccentGreen;

  @override
  Widget build(BuildContext context) {
    final recording = ref.watch(recordingSessionProvider);
    final metrics = recording.metrics;
    final error = _localError ?? recording.error;
    final glow = _glowColor(metrics);
    // «Офлайн: 0» is the *online* label; «Офлайн: 2» means two trips are still
    // queued. Comparing against the exact zero string read a queued trip as a
    // connection, so the pill claimed «Интернет подключен» while offline.
    final syncLabel = ref.watch(syncStatusLabelProvider).asData?.value;
    final online = syncLabel != null && !syncLabel.startsWith('Офлайн');
    final radii = resolveScreenCornerRadii(
      hardware: _hardwareRadii ?? ScreenCornerRadii.zero,
      viewPadding: MediaQuery.viewPaddingOf(context),
    );

    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      body: Stack(
        children: [
          // The coloured perimeter follows the physical glass: an RRect with
          // the display's own per-corner radii, inset far enough that neither
          // the stroke nor its glow can be clipped into triangles by the
          // screen's rounded mask.
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: ScreenPerimeterPainter(color: glow, radii: radii),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 22),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildTopBlock(recording, online: online),
                          const SizedBox(height: 20),
                          _buildSavingsBlock(metrics),
                          const SizedBox(height: 20),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildLiveMetrics(metrics),
                              const SizedBox(height: 10),
                              _buildSmoothnessBar(metrics),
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
                              // Enabled while collecting, and again after a
                              // failed save so the swipe is the retry.
                              SwipeToStopRail(
                                enabled:
                                    (recording.isRecording ||
                                        recording.phase ==
                                            RecordingPhase.saveFailed) &&
                                    !recording.isBusy,
                                idleLabel:
                                    recording.phase ==
                                        RecordingPhase.saveFailed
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
        ],
      ),
    );
  }

  Widget _buildTopBlock(RecordingState recording, {required bool online}) {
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
        Row(
          children: [
            Expanded(
              child: _SensorPill(
                icon: online ? Icons.wifi : Icons.wifi_off,
                label: online ? 'Интернет\nподключен' : 'Интернет\nне подключен',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SensorPill(
                icon: Icons.location_on_outlined,
                label: metrics.gpsLocked ? 'GPS\nподключен' : 'GPS\nпоиск…',
              ),
            ),
          ],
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
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          const Text(
            'Расчетная экономия',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: AppTheme.colorTextSecondary),
          ),
          const SizedBox(height: 8),
          // No locally invented economy: the server calculates the trip result.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${metrics.estimatedSavingsRub.toStringAsFixed(2)} ₽',
              style: AppTheme.tripSavingsStyle,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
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
            value: formatDistanceKm(metrics.distanceKm),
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

  /// `smoothness-bar`: «Индекс плавности» on the left, the score on the right.
  Widget _buildSmoothnessBar(TripMetrics metrics) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: Row(
        children: [
          const Flexible(
            child: Text(
              'Индекс плавности',
              style: TextStyle(
                fontSize: 13.5,
                color: AppTheme.colorTextSecondary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              '${_smoothnessScore(metrics)}/100',
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The live index stays at a perfect 100: the only harsh-manoeuvre evidence
  /// is the server's, and it does not exist until the trip is submitted.
  /// Penalising road bumps here would blame the driver for the asphalt.
  int _smoothnessScore(TripMetrics metrics) => 100;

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

/// The active-trip perimeter, shaped like the screen it is drawn on.
///
/// A square `Border.all` gets clipped by the display's rounded mask into four
/// triangles at the corners. Drawing an `RRect` with the hardware's own radii
/// keeps the stroke parallel to the glass everywhere.
///
/// Layout, from the outside in:
/// * the RRect is inset by the stroke, the glow and a small safety margin, so
///   nothing is ever under the physical corner cut;
/// * a wide translucent stroke gives the inset glow, then a crisp 3.5dp stroke
///   sits on top, exactly as `.active-trip-screen.glow-*` paints it.
class ScreenPerimeterPainter extends CustomPainter {
  final Color color;
  final ScreenCornerRadii radii;

  /// The crisp stroke, matching the web's `.glow` border.
  static const double strokeWidth = 3.5;

  /// Kept clear of the glass edge so the screen mask can never bite the stroke.
  static const double safetyMargin = 1.5;

  /// The soft halo around the crisp stroke.
  static const double glowSpread = 6.0;

  const ScreenPerimeterPainter({required this.color, required this.radii});

  @override
  void paint(Canvas canvas, Size size) {
    // Half the halo plus the stroke plus the margin: the outermost pixel the
    // glow touches is still inside the display's safe area.
    final inset = glowSpread + strokeWidth + safetyMargin;
    final rect = Rect.fromLTWH(
      inset,
      inset,
      (size.width - inset * 2).clamp(0.0, double.infinity),
      (size.height - inset * 2).clamp(0.0, double.infinity),
    );
    if (rect.width <= 0 || rect.height <= 0) return;

    // Inset the radii by the same amount: a corner arc that started at the
    // glass edge would, once the box shrinks, bulge back out past the mask.
    double corner(double radius) =>
        radius <= 0 ? 0.0 : (radius - inset).clamp(0.0, double.infinity);

    final rrect = RRect.fromRectAndCorners(
      rect,
      topLeft: Radius.circular(corner(radii.topLeft)),
      topRight: Radius.circular(corner(radii.topRight)),
      bottomLeft: Radius.circular(corner(radii.bottomLeft)),
      bottomRight: Radius.circular(corner(radii.bottomRight)),
    );

    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = glowSpread * 2 + strokeWidth
      ..color = color.withValues(alpha: 0.16)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, glowSpread);
    canvas.drawRRect(rrect, glow);

    final crisp = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = color;
    canvas.drawRRect(rrect, crisp);
  }

  @override
  bool shouldRepaint(covariant ScreenPerimeterPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radii != radii;
}

/// `sensor-pill`: a `#1C1E22` rounded pill with an icon and two-line label.
class _SensorPill extends StatelessWidget {
  final IconData icon;
  final String label;

  const _SensorPill({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppTheme.colorTextSecondary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.25,
                color: AppTheme.colorTextPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
