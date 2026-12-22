import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Small building blocks shared by the Figma-parity screens.
///
/// The web reference (`static/index.html`, `static/history.html`,
/// `static/setup.html`) draws these as inline SVG and a handful of repeated
/// card rules; reproducing them once here keeps Dashboard, History, Garage,
/// Active trip and Summary pixel-consistent instead of five near-copies.

// ── Money / distance / duration formatting ────────────────────────

/// `+0 ₽` / `+203.50 ₽` — the cockpit's `formatCockpitSavings`.
///
/// A whole number drops its decimals (`+203 ₽`), a half-ruble keeps one
/// (`+203.5 ₽`), anything else keeps two. Zero always renders `+0 ₽`; the
/// web's own `num===0?'0'` branch produces the same string after the sign.
String formatCockpitSavings(double value) {
  if (value == 0) return '+0 ₽';
  final roundedCents = (value * 100).round();
  final str = roundedCents % 10 == 0
      ? value.toStringAsFixed(1)
      : value.toStringAsFixed(2);
  return '${value >= 0 ? '+' : ''}$str ₽';
}

/// `+0.00 ₽` — the piggy bank and trip-detail amount, always two decimals.
String formatSavingsTwoDecimals(double? value) {
  if (value == null) return '—';
  return '${value >= 0 ? '+' : ''}${value.toStringAsFixed(2)} ₽';
}

/// `12.4` → `12,4 км`; sub-kilometre → `640 м` (the web's `formatDistance`).
String formatDistanceKm(double? km) {
  if (km == null) return '—';
  final value = km < 0 ? 0.0 : km;
  if (value > 0 && value < 1) return '${(value * 1000).round()} м';
  return '${value.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '')} км';
}

/// `55` → `55 с`, `3900` → `1 ч 05 мин`, `780` → `13 мин`.
///
/// A sub-minute trip must never read `0 ч 00 мин` — that looks like no trip
/// was recorded at all, while the neighbouring «Время в пробках» shows 1 мин.
String formatTripDuration(double? seconds) {
  if (seconds == null || seconds.isNaN || seconds < 0) return '—';
  final total = seconds.round();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  if (hours == 0 && minutes == 0) return '$total с';
  if (hours == 0) return '$minutes мин';
  return '$hours ч ${minutes.toString().padLeft(2, '0')} мин';
}

const List<String> _ruMonthsGenitive = [
  'января',
  'февраля',
  'марта',
  'апреля',
  'мая',
  'июня',
  'июля',
  'августа',
  'сентября',
  'октября',
  'ноября',
  'декабря',
];

/// `22 декабря, 06:52` — the web's `formatRuDateTime`.
String formatRuDateTime(DateTime? value) {
  if (value == null) return 'Сегодня';
  final local = value.toLocal();
  final day = local.day;
  final month = _ruMonthsGenitive[local.month - 1];
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$day $month, $hh:$mm';
}

/// Proper Russian pluralisation for «поездка» — `1 поездка`, `2 поездки`,
/// `5 поездок`, and the 11–14 exception that the naive mod-10 rule gets wrong.
String pluralizeTrips(int count) {
  final mod10 = count % 10;
  final mod100 = count % 100;
  if (mod10 == 1 && mod100 != 11) return '$count поездка';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 10 || mod100 >= 20)) {
    return '$count поездки';
  }
  return '$count поездок';
}

// ── Widgets ───────────────────────────────────────────────────────

/// The lime wallet glyph beside «Расчётная экономия» and «Моя копилка».
class WalletIcon extends StatelessWidget {
  final double size;
  final Color color;
  const WalletIcon({super.key, this.size = 22, this.color = AppTheme.colorAccentLime});

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _WalletPainter(color),
  );
}

class _WalletPainter extends CustomPainter {
  final Color color;
  const _WalletPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    // Body: the flap, the deep pocket and the clasp notch.
    canvas.drawPath(
      Path()
        ..moveTo(20, 12)
        ..lineTo(20, 8)
        ..lineTo(6, 8)
        ..arcToPoint(const Offset(4, 6), radius: const Radius.circular(2))
        ..arcToPoint(const Offset(6, 4), radius: const Radius.circular(2))
        ..lineTo(18, 4)
        ..lineTo(18, 8),
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(4, 6)
        ..lineTo(4, 18)
        ..arcToPoint(const Offset(6, 20), radius: const Radius.circular(2))
        ..lineTo(20, 20)
        ..lineTo(20, 16),
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(18, 12)
        ..arcToPoint(
          const Offset(16, 14),
          radius: const Radius.circular(2),
          clockwise: false,
        )
        ..arcToPoint(const Offset(18, 16), radius: const Radius.circular(2))
        ..lineTo(22, 16)
        ..lineTo(22, 12)
        ..close(),
      stroke,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WalletPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// A `#1C1E22` card with the `rgba(255,255,255,.07)` hairline, at the radius
/// the Figma screen uses for that card.
class SectionCard extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;
  final VoidCallback? onTap;

  const SectionCard({
    super.key,
    required this.child,
    this.radius = AppTheme.radiusLG,
    this.padding = const EdgeInsets.all(20),
    this.borderColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final card = Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? AppTheme.colorBorderCard),
      ),
      child: child,
    );
    if (onTap == null) return card;
    return GestureDetector(onTap: onTap, child: card);
  }
}

/// The 2-column × 3-row metric grid (`stats-grid-6`) from the trip summary and
/// the «Подробнее» modal: `#2A2D34` cells, bold value over a muted label.
///
/// Each row is laid out as an `IntrinsicHeight` Row with stretched children, so
/// a one-line label («Резкие старты») and a two-line one («Резкие торможения»)
/// share the same tile height instead of leaving a ragged row.
class TripMetricGrid extends StatelessWidget {
  /// Six `(label, value)` pairs, in reading order.
  final List<(String label, String value)> cells;
  final int columns;

  const TripMetricGrid({super.key, required this.cells, this.columns = 2});

  static const double _gap = 10;

  @override
  Widget build(BuildContext context) {
    final rows = <List<(String, String)>>[];
    for (var i = 0; i < cells.length; i += columns) {
      rows.add(cells.sublist(i, (i + columns).clamp(0, cells.length)));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var row = 0; row < rows.length; row++) ...[
          if (row > 0) const SizedBox(height: _gap),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var column = 0; column < rows[row].length; column++) ...[
                  if (column > 0) const SizedBox(width: _gap),
                  Expanded(
                    child: _StatCell(
                      label: rows[row][column].$1,
                      value: rows[row][column].$2,
                    ),
                  ),
                ],
                // A short final row keeps its tiles at one column's width
                // instead of stretching the odd cell across the whole card.
                for (
                  var filler = rows[row].length;
                  filler < columns;
                  filler++
                ) ...[
                  if (filler > 0) const SizedBox(width: _gap),
                  const Expanded(child: SizedBox.shrink()),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _StatCell extends StatelessWidget {
  final String label;
  final String value;
  const _StatCell({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCell,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              color: AppTheme.colorTextSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// The full-width lime primary button (`btn-lime-primary`: 52px, radius 16,
/// 15.5/600, `#121417` label).
class LimeButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final Key? buttonKey;
  final double height;

  const LimeButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.buttonKey,
    this.height = 52,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: height,
      child: ElevatedButton(
        key: buttonKey,
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.colorAccentLime,
          foregroundColor: AppTheme.colorBgRoot,
          disabledBackgroundColor: AppTheme.colorAccentLime.withValues(
            alpha: 0.5,
          ),
          disabledForegroundColor: AppTheme.colorBgRoot.withValues(alpha: 0.5),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        child: Text(label),
      ),
    );
  }
}
