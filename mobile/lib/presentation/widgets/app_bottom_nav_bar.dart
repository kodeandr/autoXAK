import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import 'theme.dart';

/// Which root tab a screen owns. Drives the active pill and the tap targets.
enum AppTab { history, home, garage }

/// The persistent three-tab strip from the Figma cockpit and `static/app.css`
/// `.bottom-tab-bar`.
///
/// History | Home | Garage, centred icons, active tab in a dark-olive pill
/// with a lime glyph. Wrapped in `SafeArea(top: false)` so the bar sits above
/// the Android system navigation bar (`◁ ◯ ▢`) instead of behind it.
///
/// Only the three root screens show this bar. Auth, vehicle edit, the active
/// trip, the trip summary and the permission checklist are full-screen tasks
/// and deliberately hide it.
class AppBottomNavBar extends StatelessWidget {
  /// The tab this screen is; rendered with the active pill.
  final AppTab active;

  const AppBottomNavBar({super.key, required this.active});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.colorBgRoot,
        border: Border(top: BorderSide(color: AppTheme.colorBorderSubtle)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: AppTheme.bottomNavHeight,
          child: Row(
            children: [
              _NavTab(
                tab: AppTab.history,
                active: active == AppTab.history,
                icon: const _HistoryIcon(),
                tooltip: 'История поездок',
                route: '/history',
              ),
              _NavTab(
                tab: AppTab.home,
                active: active == AppTab.home,
                icon: const _HomeIcon(),
                tooltip: 'Главный экран',
                route: '/',
              ),
              _NavTab(
                tab: AppTab.garage,
                active: active == AppTab.garage,
                icon: const _GarageIcon(),
                tooltip: 'Мой автомобиль',
                route: '/garage',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavTab extends StatelessWidget {
  final AppTab tab;
  final bool active;
  final Widget icon;
  final String tooltip;
  final String route;

  const _NavTab({
    required this.tab,
    required this.active,
    required this.icon,
    required this.tooltip,
    required this.route,
  });

  @override
  Widget build(BuildContext context) {
    final color = active
        ? AppTheme.colorAccentLime
        : AppTheme.colorTextSecondary;

    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        label: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: active ? null : () => _go(context),
          child: Center(
            child: Container(
              width: 48,
              height: 32,
              decoration: BoxDecoration(
                color: active
                    ? AppTheme.colorTabPillActive
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Center(
                child: IconTheme(
                  data: IconThemeData(color: color, size: 20),
                  child: icon,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// `go` rather than `push`: the tab bar is a root-level switch, so the back
  /// stack must not grow every time the driver changes tabs.
  void _go(BuildContext context) {
    if (route == '/') {
      context.go('/');
    } else {
      context.go(route);
    }
  }
}

// ── Figma glyphs ──────────────────────────────────────────────────
//
// The web draws these as inline SVGs with 1.9px strokes. Material's nearest
// icons (history, home, directions_car) are filled/heavier and read wrong at
// 20px against the lime pill, so the exact paths are reproduced.

const double _stroke = 1.9;

class _HistoryIcon extends StatelessWidget {
  const _HistoryIcon();

  @override
  Widget build(BuildContext context) => _NavGlyphIcon(_NavGlyph.history);
}

class _HomeIcon extends StatelessWidget {
  const _HomeIcon();

  @override
  Widget build(BuildContext context) => _NavGlyphIcon(_NavGlyph.home);
}

class _GarageIcon extends StatelessWidget {
  const _GarageIcon();

  @override
  Widget build(BuildContext context) => _NavGlyphIcon(_NavGlyph.garage);
}

/// Resolves the icon colour from the ambient [IconTheme] (which [_NavTab]
/// sets per active/inactive state) and hands it to the painter.
class _NavGlyphIcon extends StatelessWidget {
  final _NavGlyph glyph;
  const _NavGlyphIcon(this.glyph);

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? AppTheme.colorTextSecondary;
    return CustomPaint(
      size: const Size.square(20),
      painter: _NavGlyphPainter(glyph, color),
    );
  }
}

enum _NavGlyph { history, home, garage }

/// Paints the three tab glyphs on a 24×24 grid scaled to the painted box.
class _NavGlyphPainter extends CustomPainter {
  final _NavGlyph glyph;
  final Color color;
  const _NavGlyphPainter(this.glyph, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24.0;
    canvas.save();
    canvas.scale(scale, scale);

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;

    switch (glyph) {
      case _NavGlyph.history:
        _history(canvas, stroke);
      case _NavGlyph.home:
        _home(canvas, stroke);
      case _NavGlyph.garage:
        _garage(canvas, stroke);
    }
    canvas.restore();
  }

  void _history(Canvas canvas, Paint stroke) {
    // Clock face with the rewind arrow: `M3 12a9 9 0 1 0 9-9…L3 8`.
    canvas.drawArc(
      const Rect.fromLTRB(3, 3, 21, 21),
      -1.0,
      6.05,
      false,
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(3, 12)
        ..lineTo(3, 8)
        ..lineTo(7, 8),
      stroke,
    );
    canvas.drawPath(
      Path()
        ..moveTo(12, 7)
        ..lineTo(12, 12)
        ..lineTo(16, 14),
      stroke,
    );
  }

  void _home(Canvas canvas, Paint stroke) {
    canvas.drawPath(
      Path()
        ..moveTo(3, 9.5)
        ..lineTo(12, 3)
        ..lineTo(21, 9.5)
        ..lineTo(21, 20)
        ..arcToPoint(const Offset(20, 21), radius: const Radius.circular(1))
        ..lineTo(15, 21)
        ..lineTo(15, 15)
        ..lineTo(9, 15)
        ..lineTo(9, 21)
        ..lineTo(4, 21)
        ..arcToPoint(const Offset(3, 20), radius: const Radius.circular(1))
        ..close(),
      stroke,
    );
  }

  void _garage(Canvas canvas, Paint stroke) {
    canvas.drawPath(
      Path()
        ..moveTo(14, 16)
        ..lineTo(9, 16)
        ..moveTo(19, 16)
        ..lineTo(22, 16)
        ..lineTo(22, 12.85)
        ..arcToPoint(
          const Offset(21.16, 11.86),
          radius: const Radius.circular(1),
        )
        ..lineTo(16, 11)
        ..lineTo(13.3, 7.4)
        ..arcToPoint(
          const Offset(12.5, 7),
          radius: const Radius.circular(1),
        )
        ..lineTo(5.24, 7)
        ..arcToPoint(
          const Offset(3.44, 8.1),
          radius: const Radius.circular(2),
        )
        ..lineTo(2.64, 9.73)
        ..arcToPoint(
          const Offset(2, 12.42),
          radius: const Radius.circular(6),
        )
        ..lineTo(2, 16)
        ..lineTo(4, 16),
      stroke,
    );
    canvas.drawCircle(const Offset(6.5, 16.5), 2.5, stroke);
    canvas.drawCircle(const Offset(16.5, 16.5), 2.5, stroke);
  }

  @override
  bool shouldRepaint(covariant _NavGlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph || oldDelegate.color != color;
}
