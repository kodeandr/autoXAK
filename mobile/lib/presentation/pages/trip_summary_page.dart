import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/datasources/local/app_database.dart';
import '../../data/services/offline_sync_engine.dart';
import '../../domain/models/trip_result.dart';
import '../../providers/analytics_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/recovery_provider.dart';
import '../../providers/sync_provider.dart';
import '../widgets/theme.dart';
import 'dashboard_page.dart' show kNoData;

/// Post-trip screen: the server's own result when the trip is synced, and an
/// honest «expectation» state while it is still on the device.
class TripSummaryPage extends ConsumerStatefulWidget {
  final String? sessionId;
  const TripSummaryPage({super.key, this.sessionId});

  @override
  ConsumerState<TripSummaryPage> createState() => _TripSummaryPageState();
}

class _TripSummaryPageState extends ConsumerState<TripSummaryPage> {
  /// Set once we have fired the automatic attempt for this session, so a
  /// rebuild never starts a second drain.
  bool _attempted = false;
  bool _syncing = false;

  /// The engine whose `changes` stream this page is listening to (P2-3).
  OfflineSyncEngine? _boundEngine;
  StreamSubscription<String?>? _changesSub;

  @override
  void initState() {
    super.initState();
    // Background sync finishes on its own schedule. Without this subscription
    // the page keeps showing «ожидает отправки» until the user leaves and
    // comes back, because nothing tells it the row changed.
    ref.listenManual(offlineSyncEngineProvider, (previous, next) {
      _bindEngine(next.value);
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _changesSub?.cancel();
    super.dispose();
  }

  void _bindEngine(OfflineSyncEngine? engine) {
    if (identical(engine, _boundEngine)) return;
    _boundEngine = engine;
    _changesSub?.cancel();
    _changesSub = engine?.changes.listen((sessionId) {
      if (!mounted) return;
      refreshAfterSyncChange(ref, sessionId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.sessionId;
    final trip = id == null ? null : ref.watch(localTripProvider(id));

    // A trip that is still queued when this screen opens gets one automatic
    // drain attempt: online trips then transition to the real server result
    // without the user leaving the screen.
    if (id != null && trip != null) {
      final row = trip.asData?.value;
      if (row != null && row.status == 'PENDING' && !_attempted) {
        _attempted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _autoSync(id);
        });
      }
    }

    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      appBar: AppBar(
        title: const Text('Поездка завершена'),
        automaticallyImplyLeading: false,
      ),
      body: _buildBody(id, trip),
    );
  }

  Widget _buildBody(String? id, AsyncValue<PendingTripRow?>? trip) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SizedBox(height: 16),
        if (id == null || trip == null)
          const _CenteredMessage('Поездка не найдена')
        else
          trip.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (error, stack) => const _CenteredMessage(
              'Не удалось прочитать сохранённую поездку',
            ),
            data: (row) {
              if (row == null) {
                return const _CenteredMessage('Поездка не найдена');
              }
              final result = decodeServerResult(row.serverResult);
              if (row.status == 'SYNCED' && result != null) {
                return _SyncedResult(result: result, fallback: row);
              }
              if (row.status == 'FAILED_PERMANENT') {
                return _FailedResult(
                  row: row,
                  syncing: _syncing,
                  onRetry: () => _manualRetry(id),
                );
              }
              return _PendingResult(
                row: row,
                syncing: _syncing,
                onRetry: () => _manualRetry(id),
              );
            },
          ),
        const SizedBox(height: 28),
        ElevatedButton(
          key: const Key('trip-summary-home'),
          onPressed: () => _goHome(),
          child: const Text('На главный экран'),
        ),
      ],
    );
  }

  Future<void> _autoSync(String sessionId) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await attemptSyncForTrip(ref, sessionId);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// Every send path on this page goes through the targeted retry, and the
  /// `_syncing` flag keeps a double-tap from starting two drains.
  Future<void> _manualRetry(String sessionId) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await ref.read(retryQueuedTripProvider)(ref, sessionId);
      if (!mounted) return;
      ref.invalidate(localTripProvider(sessionId));
      refreshAfterSyncChange(ref, sessionId);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _goHome() {
    final userId = ref.read(authProvider).asData?.value?.userId;
    if (userId != null) refreshAfterSyncChange(ref, widget.sessionId, userId);
    context.go('/');
  }
}

// ── synced: the server's own ExtendedTripCalculationResult ─────────

class _SyncedResult extends StatelessWidget {
  final Map<String, dynamic> result;
  final PendingTripRow fallback;

  const _SyncedResult({required this.result, required this.fallback});

  @override
  Widget build(BuildContext context) {
    final data = TripResult.fromJson(result);
    final duration =
        data.durationSeconds ??
        (fallback.endedAtMs - fallback.startedAtMs) / 1000;

    // Two different promises live on this screen: the trip reaching the
    // server, and money actually being credited for it. `RECORDED` — and any
    // payload without a calculated saving (`insufficient_observations`) —
    // is the first without the second, and must never say «Выгода сохранена».
    final savings = data.costSavingsRub;
    final credited = data.status != 'RECORDED' && savings != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(
          credited ? Icons.check_circle_outline : Icons.cloud_done_outlined,
          size: 44,
          color: credited
              ? AppTheme.colorAccentGreen
              : AppTheme.colorAccentYellow,
        ),
        const SizedBox(height: 10),
        Text(
          credited ? 'Выгода сохранена' : 'Поездка сохранена',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          credited
              ? 'Сэкономлено на топливе относительно лихача'
              : 'Недостаточно данных для расчёта',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 12.5,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          credited
              ? '${savings >= 0 ? '+' : ''}'
                    '${savings.toStringAsFixed(2)} ₽'
              : kNoData,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 44,
            fontWeight: FontWeight.w700,
            letterSpacing: -1,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 24),
        _MetricGrid(
          cells: [
            (
              'Плавность',
              data.smoothScore == null ? kNoData : '${data.smoothScore}/100',
            ),
            ('Резкие старты', data.harshAccelCount?.toString() ?? kNoData),
            ('Резкие торможения', data.harshBrakeCount?.toString() ?? kNoData),
            ('Простой', _idleLabel(data)),
            (
              'Расстояние',
              data.distanceKm == null ? kNoData : data.formattedDistance,
            ),
            (
              'Длительность',
              duration.toDouble() <= 0
                  ? kNoData
                  : _durationLabel(duration.toDouble()),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SelectableText(
          fallback.sessionId,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 11,
            color: AppTheme.colorTextSecondary,
          ),
        ),
      ],
    );
  }

  String _idleLabel(TripResult data) {
    final minutes = data.idleMinutes;
    return minutes == null ? kNoData : '$minutes мин';
  }
}

// ── pending: on the device, not yet calculated ─────────────────────

class _PendingResult extends StatelessWidget {
  final PendingTripRow row;
  final bool syncing;
  final VoidCallback? onRetry;

  const _PendingResult({
    required this.row,
    required this.syncing,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final seconds = ((row.endedAtMs - row.startedAtMs) / 1000);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(
          Icons.save_outlined,
          size: 48,
          color: AppTheme.colorAccentYellow,
        ),
        const SizedBox(height: 16),
        Text(
          row.lastError == null
              ? 'Поездка сохранена на устройстве — ожидает отправки'
              : 'Поездка сохранена на устройстве — ошибка отправки',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        if (row.lastError != null) ...[
          const SizedBox(height: 12),
          Text(
            row.lastError!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppTheme.colorAccentRed,
              fontSize: 13,
            ),
          ),
        ],
        const SizedBox(height: 12),
        const Text(
          'Экономия ещё не рассчитана и не зачислена. Результат появится '
          'автоматически после отправки на сервер.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppTheme.colorTextSecondary),
        ),
        const SizedBox(height: 20),
        Text(
          'Время поездки: ${_durationClock(seconds)}',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        if (syncing)
          const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 10),
              Text(
                'Отправка на сервер…',
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
            ],
          )
        else
          Center(
            child: TextButton(
              onPressed: onRetry,
              child: const Text('Отправить сейчас'),
            ),
          ),
        const SizedBox(height: 12),
        SelectableText(
          row.sessionId,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 12,
            color: AppTheme.colorTextSecondary,
          ),
        ),
      ],
    );
  }
}

// ── failed permanently: the engine's Russian reason ────────────────

class _FailedResult extends StatelessWidget {
  final PendingTripRow row;
  final bool syncing;
  final VoidCallback? onRetry;

  const _FailedResult({required this.row, required this.syncing, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(
          Icons.error_outline,
          size: 48,
          color: AppTheme.colorAccentRed,
        ),
        const SizedBox(height: 16),
        const Text(
          'Не удалось отправить поездку на сервер',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        if (row.lastError != null) ...[
          const SizedBox(height: 12),
          Text(
            row.lastError!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppTheme.colorAccentRed,
              fontSize: 13,
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          'Время поездки: '
          '${_durationClock((row.endedAtMs - row.startedAtMs) / 1000)}',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        OutlinedButton(
          key: const Key('trip-summary-retry'),
          // `null` while a send is in flight: the guard the page state holds
          // makes a second drain impossible even from a fast double-tap.
          onPressed: syncing ? null : onRetry,
          child: syncing
              ? const SizedBox(
                  height: 16,
                  width: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Повторить отправку'),
        ),
        const SizedBox(height: 10),
        SelectableText(
          row.sessionId,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 12,
            color: AppTheme.colorTextSecondary,
          ),
        ),
      ],
    );
  }
}

// ── shared bits ───────────────────────────────────────────────────

class _MetricGrid extends StatelessWidget {
  final List<(String, String)> cells;
  const _MetricGrid({required this.cells});

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.15,
      children: cells
          .map(
            (cell) => Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppTheme.colorBgCard,
                borderRadius: BorderRadius.circular(AppTheme.radiusMD),
                border: Border.all(color: AppTheme.colorBorderCard),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FittedBox(
                    child: Text(
                      cell.$2,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    cell.$1,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 9.5,
                      color: AppTheme.colorTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }
}

class _CenteredMessage extends StatelessWidget {
  final String text;
  const _CenteredMessage(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Text(text, textAlign: TextAlign.center),
    );
  }
}

/// `4500` → `01:15:00`, `95` → `01:35`.
String _durationClock(double seconds) {
  if (seconds.isNaN || seconds < 0) return kNoData;
  final total = seconds.round();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final secs = total % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = secs.toString().padLeft(2, '0');
  return hours > 0 ? '${hours.toString().padLeft(2, '0')}:$mm:$ss' : '$mm:$ss';
}

/// `780` sec → `13 мин`; `3900` → `1 ч 05 мин`.
String _durationLabel(double seconds) {
  final total = seconds.round();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  // A sub-minute trip used to round to «0 мин», which reads as "no trip was
  // recorded" while «Простой» beside it showed 1 мин. Show seconds instead.
  if (hours == 0 && minutes == 0) return '$total с';
  if (hours == 0) return '$minutes мин';
  return '$hours ч ${minutes.toString().padLeft(2, '0')} мин';
}
