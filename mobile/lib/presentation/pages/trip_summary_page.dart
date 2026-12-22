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
import '../widgets/figma_kit.dart';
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

    // A centered dark modal card over the dimmed cockpit, as the Figma summary
    // overlay is. The card owns the whole result; the only exit is the CTA.
    return Scaffold(
      backgroundColor: const Color(0xFF08090B),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: _SummaryCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Итог поездки',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.colorTextPrimary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (id == null || trip == null)
                    _CenteredMessage('Поездка не найдена', onHome: _goHome)
                  else
                    trip.when(
                      loading: () => const Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                      error: (error, stack) => _CenteredMessage(
                        'Не удалось прочитать сохранённую поездку',
                        onHome: _goHome,
                      ),
                      data: (row) {
                        if (row == null) {
                          return _CenteredMessage(
                            'Поездка не найдена',
                            onHome: _goHome,
                          );
                        }
                        final result = decodeServerResult(row.serverResult);
                        if (row.status == 'SYNCED' && result != null) {
                          return _SyncedResult(
                            result: result,
                            fallback: row,
                            onHome: _goHome,
                          );
                        }
                        if (row.status == 'FAILED_PERMANENT') {
                          return _FailedResult(
                            row: row,
                            syncing: _syncing,
                            onRetry: () => _manualRetry(id),
                            onHome: _goHome,
                          );
                        }
                        return _PendingResult(
                          row: row,
                          syncing: _syncing,
                          onRetry: () => _manualRetry(id),
                          onHome: _goHome,
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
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
  final VoidCallback onHome;

  const _SyncedResult({
    required this.result,
    required this.fallback,
    required this.onHome,
  });

  @override
  Widget build(BuildContext context) {
    final data = TripResult.fromJson(result);
    final duration =
        data.durationSeconds ??
        (fallback.endedAtMs - fallback.startedAtMs) / 1000;

    // Two different promises live on this screen: the trip reaching the
    // server, and money actually being credited for it. `RECORDED` — and any
    // payload without a calculated saving (`insufficient_observations`) —
    // is the first without the second, and must never say «Оценка сохранена».
    final savings = data.costSavingsRub;
    final credited = data.status != 'RECORDED' && savings != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TrophyBadge(
          label: credited ? 'Оценка сохранена' : 'Поездка сохранена',
        ),
        const SizedBox(height: 14),
        Text(
          credited ? formatSavingsTwoDecimals(savings) : '—',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 46,
            height: 1.1,
            fontWeight: FontWeight.w700,
            letterSpacing: -1,
            fontFeatures: [FontFeature.tabularFigures()],
            color: AppTheme.colorTextPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          credited
              ? 'Расчётная экономия на топливе\nотносительно базового лихача'
              : 'Недостаточно данных для расчёта',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            height: 1.4,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(height: 18),
        TripMetricGrid(cells: _cells(data, duration.toDouble())),
        const SizedBox(height: 18),
        _SmoothnessRow(score: data.smoothScore),
        const SizedBox(height: 18),
        // Only a trip the server actually credited may say «Зачислить в
        // копилку»; a RECORDED trip was stored, not paid, so it just leaves.
        LimeButton(
          label: credited ? 'Зачислить в копилку' : 'На главный экран',
          onPressed: onHome,
          buttonKey: const Key('trip-summary-home'),
        ),
      ],
    );
  }

  /// The six Figma tiles. A metric the payload did not carry is `—`.
  List<(String, String)> _cells(TripResult data, double durationSeconds) => [
    (
      'Резкие старты',
      data.harshAccelCount?.toString() ?? '—',
    ),
    (
      'Резкие торможения',
      data.harshBrakeCount?.toString() ?? '—',
    ),
    ('Время в пробках', _idleLabel(data)),
    (
      'Неровности',
      data.roadAnomaliesCount?.toString() ?? '—',
    ),
    (
      'Дистанция',
      data.distanceKm == null ? '—' : data.formattedDistance,
    ),
    (
      'Время поездки',
      durationSeconds <= 0 ? '—' : formatTripDuration(durationSeconds),
    ),
  ];

  String _idleLabel(TripResult data) {
    final minutes = data.idleMinutes;
    return minutes == null ? '—' : '$minutes мин';
  }
}

// ── pending: on the device, not yet calculated ─────────────────────

class _PendingResult extends StatelessWidget {
  final PendingTripRow row;
  final bool syncing;
  final VoidCallback? onRetry;
  final VoidCallback onHome;

  const _PendingResult({
    required this.row,
    required this.syncing,
    required this.onHome,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final seconds = ((row.endedAtMs - row.startedAtMs) / 1000);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TrophyBadge(
          label: row.lastError == null
              ? 'Ожидает синхронизации'
              : 'Ошибка отправки',
        ),
        const SizedBox(height: 14),
        const Text(
          '—',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 46,
            height: 1.1,
            fontWeight: FontWeight.w700,
            letterSpacing: -1,
            color: AppTheme.colorTextPrimary,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Расчётная экономия на топливе\nотносительно базового лихача',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(height: 18),
        // The honest banner: the trip is safe on the device, and the result
        // is genuinely not computed yet — not a network claim about a server
        // answer.
        const _OfflineBanner(
          title: 'Поездка сохранена на устройстве',
          subtitle:
              'Экономия ещё не рассчитана и не зачислена. Результат появится '
              'автоматически после отправки на сервер.',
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
        const SizedBox(height: 14),
        _SmoothnessRow(
          score: null,
          leadingLabel: 'Время поездки',
          valueOverride: _durationClock(seconds),
        ),
        const SizedBox(height: 18),
        if (syncing)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Row(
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
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Center(
              child: TextButton(
                onPressed: onRetry,
                child: const Text('Отправить сейчас'),
              ),
            ),
          ),
        // Nothing has been credited yet, so the only honest label is the exit.
        LimeButton(
          label: 'На главный экран',
          onPressed: onHome,
          buttonKey: const Key('trip-summary-home'),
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
  final VoidCallback onHome;

  const _FailedResult({
    required this.row,
    required this.syncing,
    required this.onHome,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _TrophyBadge(label: 'Ошибка отправки'),
        const SizedBox(height: 14),
        const Text(
          '—',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 46,
            height: 1.1,
            fontWeight: FontWeight.w700,
            letterSpacing: -1,
            color: AppTheme.colorTextPrimary,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Не удалось отправить поездку на сервер',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(height: 18),
        // A server rejection is never dressed up as a missing network: the
        // engine's own reason is what the driver sees.
        if (row.lastError != null)
          _OfflineBanner(
            title: 'Сервер отклонил поездку',
            subtitle: row.lastError!,
          ),
        const SizedBox(height: 14),
        _SmoothnessRow(
          score: null,
          leadingLabel: 'Время поездки',
          valueOverride: _durationClock((row.endedAtMs - row.startedAtMs) / 1000),
        ),
        const SizedBox(height: 18),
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
        // The send failed, so nothing was credited: leaving is the only exit.
        LimeButton(
          label: 'На главный экран',
          onPressed: onHome,
          buttonKey: const Key('trip-summary-home'),
        ),
      ],
    );
  }
}

// ── shared bits ───────────────────────────────────────────────────

/// `summary-card`: the `#22252A` modal panel, radius 26, 22/18/20 padding.
class _SummaryCard extends StatelessWidget {
  final Widget child;
  const _SummaryCard({required this.child});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(18, 22, 18, 20),
    decoration: BoxDecoration(
      color: AppTheme.colorBgModal,
      borderRadius: BorderRadius.circular(AppTheme.radiusXL),
      border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.09)),
    ),
    child: child,
  );
}

/// The lime trophy chip above the amount (`trophy-badge`).
class _TrophyBadge extends StatelessWidget {
  final String label;
  const _TrophyBadge({required this.label});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: AppTheme.colorLimeDimBg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(
          Icons.emoji_events_outlined,
          size: 18,
          color: AppTheme.colorAccentLime,
        ),
      ),
      const SizedBox(width: 8),
      Text(
        label,
        style: const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          color: AppTheme.colorAccentLime,
        ),
      ),
    ],
  );
}

/// `smoothness-bar`: a `#2A2D34` row with a label and a value.
class _SmoothnessRow extends StatelessWidget {
  final int? score;
  final String leadingLabel;
  final String? valueOverride;

  const _SmoothnessRow({
    required this.score,
    this.leadingLabel = 'Индекс плавности',
    this.valueOverride,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    decoration: BoxDecoration(
      color: AppTheme.colorBgCell,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        Flexible(
          child: Text(
            leadingLabel,
            style: const TextStyle(
              fontSize: 13.5,
              color: AppTheme.colorTextSecondary,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            valueOverride ?? (score == null ? '— / 100' : '$score / 100'),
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

/// The inline static banner (`offline-banner`) used for the on-device and
/// server-error states. It states the fact in hand, never a fake network
/// outage on a 4xx/5xx answer.
class _OfflineBanner extends StatelessWidget {
  final String title;
  final String subtitle;
  const _OfflineBanner({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    decoration: BoxDecoration(
      color: AppTheme.colorBgCell,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppTheme.colorBorderCard),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Icon(
            Icons.cloud_off,
            size: 20,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.colorTextPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// A fallback state, never a dead end: whatever went wrong reading the trip,
/// there is always a way back to the cockpit.
class _CenteredMessage extends StatelessWidget {
  final String text;
  final VoidCallback? onHome;
  const _CenteredMessage(this.text, {this.onHome});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Text(text, textAlign: TextAlign.center),
        ),
        if (onHome != null)
          LimeButton(
            label: 'На главный экран',
            onPressed: onHome,
            buttonKey: const Key('trip-summary-home'),
          ),
      ],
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
