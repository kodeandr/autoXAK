import 'package:material_ui/material_ui.dart';

import '../../domain/models/dashboard_snapshot.dart';
import 'theme.dart';

/// «Динамика прогресса» — the history page's smoothness chart.
///
/// Mirrors `static/progress.js`: a lime (`#D2FA58`) polyline over the
/// non-null daily scores on a `#1C1E22` card, gridlines at 0 / 50 / 100 and
/// the period's start/end dates underneath. Days without a scored trip break
/// the line instead of being drawn as zero, and a period with no scored points
/// renders an explicit Russian empty state — never an empty frame.
class ProgressChartCard extends StatelessWidget {
  final int days;

  /// The `/progress` payload, or `null` while it is still loading.
  final ProgressSnapshot? snapshot;
  final bool failed;

  /// When false the widget paints only the chart body — no card background,
  /// no border, no title row — so it can sit inside the History page's
  /// «Динамика прогресса» card, which owns that chrome and the period toggle.
  final bool chrome;

  const ProgressChartCard({
    super.key,
    required this.days,
    this.snapshot,
    this.failed = false,
    this.chrome = true,
  });

  /// A period needs at least two scored days before a trend is a trend
  /// (`app/services/progress.py`, `sufficient_data`).
  static bool hasPoints(ProgressSnapshot? snapshot) {
    if (snapshot == null) return false;
    return snapshot.points.any((point) => point.score != null);
  }

  @override
  Widget build(BuildContext context) {
    final data = snapshot;
    final scored = hasPoints(data);

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (chrome) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Динамика прогресса',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              Text(
                'за $days дней',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
          if (data == null)
            const SizedBox(
              height: 150,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (!scored)
            SizedBox(
              height: 150,
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.show_chart,
                      size: 26,
                      color: AppTheme.colorTextSecondary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      failed
                          ? 'Не удалось загрузить прогресс'
                          : 'Нет оценённых поездок за $days дней. '
                                'Совершите поездку, чтобы увидеть прогресс.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.colorTextSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            SizedBox(
              height: 150,
              width: double.infinity,
              child: CustomPaint(
                painter: _ProgressChartPainter(
                  points: data.points,
                  days: days,
                ),
              ),
            ),
          if (scored) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  data?.periodStart ?? '',
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppTheme.colorTextSecondary,
                  ),
                ),
                Text(
                  data?.periodEnd ?? '',
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppTheme.colorTextSecondary,
                  ),
                ),
              ],
            ),
          ],
        ],
      );

    if (!chrome) return body;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: body,
    );
  }
}

class _ProgressChartPainter extends CustomPainter {
  final List<ProgressPoint> points;
  final int days;

  const _ProgressChartPainter({required this.points, required this.days});

  static const double _leftGutter = 26;
  static const double _bottomGutter = 6;
  static const List<int> _gridValues = [0, 50, 100];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= _leftGutter || size.height <= _bottomGutter) return;

    final plot = Rect.fromLTRB(
      _leftGutter,
      0,
      size.width,
      size.height - _bottomGutter,
    );

    // Gridlines + score labels (0 / 50 / 100), same values as the web chart.
    final gridPaint = Paint()
      ..color = AppTheme.colorBorderInput
      ..strokeWidth = 1;
    for (final value in _gridValues) {
      final y = plot.bottom - plot.height * (value / 100.0);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      _label(canvas, '$value', Offset(0, y - 7), alignEnd: true);
    }

    final count = points.isEmpty ? days : points.length;
    final step = count <= 1 ? 0.0 : plot.width / (count - 1);

    final dotPaint = Paint()..color = AppTheme.colorAccentLime;
    final linePaint = Paint()
      ..color = AppTheme.colorAccentLime
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    // Each run of consecutive scored days is its own polyline: a gap is a day
    // with no score, not a zero.
    var run = <Offset>[];
    void flushRun() {
      if (run.length > 1) {
        final path = Path()..moveTo(run.first.dx, run.first.dy);
        for (final offset in run.skip(1)) {
          path.lineTo(offset.dx, offset.dy);
        }
        canvas.drawPath(path, linePaint);
      }
      run = <Offset>[];
    }

    for (var i = 0; i < points.length; i++) {
      final score = points[i].score;
      if (score == null) {
        flushRun();
        continue;
      }
      final clamped = score.clamp(0.0, 100.0);
      final x = plot.left + step * i;
      final y = plot.bottom - plot.height * (clamped / 100.0);
      run.add(Offset(x, y));
      canvas.drawCircle(Offset(x, y), 2.6, dotPaint);
    }
    flushRun();
  }

  void _label(
    Canvas canvas,
    String text,
    Offset offset, {
    bool alignEnd = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontSize: 9.5,
          color: AppTheme.colorTextSecondary,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      alignEnd ? Offset(offset.dx + _leftGutter - 6 - painter.width, offset.dy) : offset,
    );
  }

  @override
  bool shouldRepaint(covariant _ProgressChartPainter oldDelegate) {
    if (oldDelegate.days != days) return true;
    if (oldDelegate.points.length != points.length) return true;
    for (var i = 0; i < points.length; i++) {
      if (oldDelegate.points[i].date != points[i].date) return true;
      if (oldDelegate.points[i].score != points[i].score) return true;
    }
    return false;
  }
}
