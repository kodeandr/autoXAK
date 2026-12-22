import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// The lime outline car from the Figma garage screen (`static/setup.html`
/// `.car-svg`, viewBox `0 0 280 135`).
///
/// Reproduced as a [CustomPaint] rather than a bundled SVG so the app keeps
/// zero new assets and the stroke scales crisply at any width.
class CarIllustration extends StatelessWidget {
  final double width;
  final Color color;

  const CarIllustration({
    super.key,
    this.width = 276,
    this.color = AppTheme.colorAccentLime,
  });

  /// The source viewBox, so callers can reserve the right aspect ratio.
  static const double aspectRatio = 280 / 135;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(width, width / aspectRatio),
    painter: _CarPainter(color),
  );
}

/// The soft dark-olive disc behind the car
/// (`.car-illustration-circle`: 176px, `rgba(210,250,88,.045)`).
class CarIllustrationDisc extends StatelessWidget {
  final double diameter;
  const CarIllustrationDisc({super.key, this.diameter = 176});

  @override
  Widget build(BuildContext context) => Container(
    width: diameter,
    height: diameter,
    decoration: const BoxDecoration(
      color: Color.fromRGBO(210, 250, 88, 0.045),
      shape: BoxShape.circle,
    ),
  );
}

class _CarPainter extends CustomPainter {
  final Color color;
  const _CarPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 280.0, size.height / 135.0);

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    final fill = Paint()..color = AppTheme.colorBgCard;

    // Body: bonnet, roofline, boot and the two wheel arches.
    canvas.drawPath(
      Path()
        ..moveTo(51, 96)
        ..lineTo(22, 96)
        ..cubicTo(18.5, 96, 16, 93.5, 16, 90)
        ..lineTo(16, 71)
        ..cubicTo(16, 63.5, 21, 58.5, 28, 57)
        ..lineTo(58, 51)
        ..lineTo(86, 20)
        ..cubicTo(90, 15.5, 95.5, 13, 102, 13)
        ..lineTo(165, 13)
        ..cubicTo(172, 13, 178, 16, 182.5, 21.5)
        ..lineTo(210, 55)
        ..lineTo(251, 64)
        ..cubicTo(259, 65.8, 264, 72, 264, 80)
        ..lineTo(264, 96)
        ..lineTo(227, 96),
      stroke,
    );

    // Sill between the wheels.
    canvas.drawLine(const Offset(91, 96), const Offset(187, 96), stroke);

    // Rear and front glass.
    canvas.drawPath(
      Path()
        ..moveTo(70, 50)
        ..lineTo(93, 23)
        ..lineTo(132, 23)
        ..lineTo(132, 50)
        ..close(),
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(143, 50)
        ..lineTo(143, 23)
        ..lineTo(167, 23)
        ..lineTo(192, 50)
        ..close(),
      stroke,
    );

    // Wheels: card-coloured hub so the arches read as cut-outs.
    for (final cx in [71.0, 207.0]) {
      canvas.drawCircle(Offset(cx, 96), 20, fill);
      canvas.drawCircle(Offset(cx, 96), 20, stroke);
      canvas.drawCircle(Offset(cx, 96), 11.5, stroke);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CarPainter oldDelegate) =>
      oldDelegate.color != color;
}
