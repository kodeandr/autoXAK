import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A deliberate, release-to-confirm stop control. The callback owns persistence
/// and navigation; a failed callback unlocks the rail for another attempt.
class SwipeToStopRail extends StatefulWidget {
  const SwipeToStopRail({
    super.key,
    required this.onStop,
    this.enabled = true,
    this.idleLabel,
  });

  final Future<void> Function() onStop;
  final bool enabled;

  /// Replaces «Свайп для завершения» when the action is something other than
  /// stopping — e.g. retrying a failed save, where the sensors are already off.
  final String? idleLabel;

  @override
  State<SwipeToStopRail> createState() => _SwipeToStopRailState();
}

class _SwipeToStopRailState extends State<SwipeToStopRail>
    with SingleTickerProviderStateMixin {
  static const double _thumbWidth = 56;
  static const double _padding = 4;
  static const double _threshold = 0.75;

  late final AnimationController _snapController;
  double _dragDx = 0;
  double _snapFrom = 0;
  bool _stopping = false;
  bool _completed = false;
  bool _dragging = false;
  String? _failure;

  bool get _interactive => widget.enabled && !_stopping && !_completed;

  double get _visualDx => _snapController.isAnimating
      ? _snapFrom * (1 - Curves.easeOut.transform(_snapController.value))
      : _dragDx;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
  }

  @override
  void didUpdateWidget(covariant SwipeToStopRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && !_stopping && !_completed) {
      _snapBack();
    }
  }

  @override
  void dispose() {
    _snapController.dispose();
    super.dispose();
  }

  void _snapBack() {
    _snapFrom = _visualDx;
    _dragDx = 0;
    _dragging = false;
    _snapController.forward(from: 0);
  }

  Future<void> _stop(double maxDrag) async {
    if (!_interactive || maxDrag <= 0 || _visualDx / maxDrag < _threshold) {
      return;
    }
    _snapController.stop();
    setState(() {
      _stopping = true;
      _dragging = false;
      _dragDx = maxDrag;
      _failure = null;
    });

    try {
      await widget.onStop();
      if (!mounted) return;
      setState(() {
        _stopping = false;
        _completed = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _stopping = false;
        _failure = 'Не удалось завершить поездку. Повторите свайп.';
        _snapBack();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 64,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxDrag = math.max(
            0.0,
            constraints.maxWidth - _thumbWidth - 2 * _padding,
          );
          return AnimatedBuilder(
            animation: _snapController,
            builder: (context, child) {
              final dx = _visualDx.clamp(0.0, maxDrag).toDouble();
              final progress = maxDrag > 0 ? dx / maxDrag : 0.0;
              final ready = progress >= _threshold;
              final label = _stopping
                  ? 'Завершаем поездку…'
                  : _completed
                  ? 'Поездка завершена'
                  : ready
                  ? 'Отпустите для остановки'
                  : widget.idleLabel ?? 'Свайп для завершения';

              // Reserve a whole thumb at the resting end. Hide the label while
              // the moving thumb crosses its safe area instead of painting text
              // over the red control. At the far end the label moves to the left.
              final labelOnLeft = ready || _stopping || _completed;
              final labelLeft = labelOnLeft ? 8.0 : 68.0;
              final thumbLeft = _padding + dx;
              final labelRight = labelOnLeft
                  ? thumbLeft - 8
                  : constraints.maxWidth - 8;
              final crossesLabel =
                  thumbLeft < labelRight && thumbLeft + _thumbWidth > labelLeft;

              return Semantics(
                container: true,
                button: true,
                enabled: _interactive,
                liveRegion: true,
                label: _failure ?? label,
                hint: 'Проведите вправо до конца и отпустите',
                value: '${(progress * 100).round()}%',
                increasedValue:
                    '${((progress + 0.25).clamp(0, 1) * 100).round()}%',
                decreasedValue:
                    '${((progress - 0.25).clamp(0, 1) * 100).round()}%',
                // Assistive actions move the same thumb; confirmation must
                // satisfy the same threshold as a physical release.
                onIncrease: _interactive && maxDrag > 0
                    ? () {
                        _snapController.stop();
                        setState(
                          () => _dragDx = math.min(maxDrag, dx + maxDrag / 4),
                        );
                      }
                    : null,
                onDecrease: _interactive && maxDrag > 0
                    ? () {
                        _snapController.stop();
                        setState(() => _dragDx = math.max(0, dx - maxDrag / 4));
                      }
                    : null,
                onTap: _interactive && ready ? () => _stop(maxDrag) : null,
                child: ExcludeSemantics(
                  child: Listener(
                    onPointerCancel: (_) {
                      // Once accepted, Flutter can report a cancelled pointer
                      // through drag-end. Reset before the recognizer sees it.
                      if (_interactive) setState(_snapBack);
                    },
                    child: GestureDetector(
                      key: const ValueKey('swipe-to-stop-track'),
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragStart: _interactive && maxDrag > 0
                          ? (details) {
                              final currentDx = _visualDx;
                              _snapController.stop();
                              setState(() {
                                _dragDx = currentDx;
                                _dragging = true;
                                _failure = null;
                              });
                            }
                          : null,
                      onHorizontalDragUpdate: _interactive && maxDrag > 0
                          ? (details) {
                              if (!_dragging) return;
                              setState(() {
                                _dragDx = (_dragDx + details.delta.dx)
                                    .clamp(0.0, maxDrag)
                                    .toDouble();
                              });
                            }
                          : null,
                      onHorizontalDragEnd: _interactive && maxDrag > 0
                          ? (details) {
                              if (!_dragging) return;
                              if (_dragDx / maxDrag >= _threshold) {
                                _stop(maxDrag);
                              } else {
                                setState(_snapBack);
                              }
                            }
                          : null,
                      onHorizontalDragCancel: _interactive
                          ? () => setState(_snapBack)
                          : null,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppTheme.colorBgCard,
                          border: Border.all(color: AppTheme.colorBorderCard),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Stack(
                          children: [
                            Positioned(
                              left: labelLeft,
                              right: constraints.maxWidth - labelRight,
                              top: 0,
                              bottom: 0,
                              child: Opacity(
                                opacity: crossesLabel ? 0 : 1,
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      label,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        color: AppTheme.colorTextSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: thumbLeft,
                              top: _padding,
                              bottom: _padding,
                              width: _thumbWidth,
                              child: DecoratedBox(
                                key: const ValueKey('swipe-to-stop-thumb'),
                                decoration: BoxDecoration(
                                  // Figma `.swipe-thumb`: the brand lime, not a
                                  // red alarm colour. Red is reserved for the
                                  // rough-trip perimeter.
                                  color: AppTheme.colorAccentLime.withValues(
                                    alpha: widget.enabled || _stopping
                                        ? 1
                                        : 0.5,
                                  ),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Center(
                                  child: _stopping
                                      ? const SizedBox(
                                          width: 22,
                                          height: 22,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: AppTheme.colorBgRoot,
                                          ),
                                        )
                                      : Icon(
                                          _completed
                                              ? Icons.check
                                              : Icons.arrow_forward,
                                          color: AppTheme.colorBgRoot,
                                          size: 24,
                                        ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
