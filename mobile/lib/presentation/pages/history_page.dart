import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../domain/models/dashboard_snapshot.dart';
import '../../domain/models/history_data.dart';
import '../../providers/analytics_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/dashboard_provider.dart';
import '../../providers/sync_provider.dart';
import '../widgets/app_bottom_nav_bar.dart';
import '../widgets/figma_kit.dart';
import '../widgets/progress_chart_card.dart';
import '../widgets/theme.dart';

/// Copy shown wherever a metric could not be confirmed by the server.
const String kHistoryNoData = 'нет данных';

/// History page — merged server + local trips, matching `static/history.html`.
class HistoryPage extends ConsumerStatefulWidget {
  const HistoryPage({super.key});

  @override
  ConsumerState<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends ConsumerState<HistoryPage> {
  int _timePeriod = 7; // 7 or 30 days
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);

    return authState.when(
      data: (session) {
        if (session == null) return const SizedBox();

        return Scaffold(
          backgroundColor: AppTheme.colorBgRoot,
          body: Column(
            children: [
              Expanded(
                child: SafeArea(
                  bottom: false,
                  child: RefreshIndicator(
                    onRefresh: () => _refreshAll(session.userId),
                    child: _buildHistoryView(session.userId),
                  ),
                ),
              ),
              const AppBottomNavBar(active: AppTab.history),
            ],
          ),
        );
      },
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => const Scaffold(
        body: Center(child: Text('Не удалось загрузить данные')),
      ),
    );
  }

  Future<void> _refreshAll(String userId) async {
    refreshHistoryProviders(ref);
    ref.invalidate(historyProvider(userId));
    // Await the rebuilt future so the pull-to-refresh spinner is not a no-op.
    try {
      await ref.read(historyProvider(userId).future);
    } catch (_) {
      // The error is rendered by the provider itself.
    }
  }

  Widget _buildHistoryView(String userId) {
    final history = ref.watch(historyProvider(userId));
    final progress = ref.watch(progressPointsProvider((userId, _timePeriod)));

    return history.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          SizedBox(height: 80),
          Center(child: Text('Не удалось загрузить данные')),
        ],
      ),
      data: (load) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            const Text(
              'История поездок',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: AppTheme.colorTextPrimary,
              ),
            ),
            const SizedBox(height: 16),
            _buildPiggyBankCard(load),
            const SizedBox(height: 16),
            _buildProgressCard(progress),
            const SizedBox(height: 16),
            _buildOfflineQueueBanner(load),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 2, 4, 0),
              child: Text(
                'Расчетная экономия по поездкам',
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildTripList(userId, load),
          ],
        );
      },
    );
  }

  // ── «Моя копилка» ─────────────────────────────────────────────

  Widget _buildPiggyBankCard(HistoryLoad load) {
    // Sum of the rows actually on screen, so the total and the list below it
    // can never disagree. A trip the server has not priced contributes
    // nothing rather than a guessed figure.
    final priced = load.trips.where((trip) => trip.savingsRub != null);
    final total = priced.fold<double>(
      0,
      (sum, trip) => sum + trip.savingsRub!,
    );
    final count = load.trips.length;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Expanded(
                child: Text(
                  'Моя копилка',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.colorTextPrimary,
                  ),
                ),
              ),
              WalletIcon(),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            formatSavingsTwoDecimals(total),
            style: const TextStyle(
              fontSize: 44,
              height: 1.1,
              fontWeight: FontWeight.w700,
              letterSpacing: -1,
              fontFeatures: [FontFeature.tabularFigures()],
              color: AppTheme.colorAccentLime,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            pluralizeTrips(count),
            style: const TextStyle(
              fontSize: 13,
              color: AppTheme.colorTextSecondary,
            ),
          ),
        ],
      ),
    );
  }

  // ── «Динамика прогресса» ──────────────────────────────────────

  /// The 7/30-day switch lives *inside* the card on a `#121417` track, with
  /// the selected half as a soft dark-olive pill and lime text — the Figma
  /// history screen, not a bright lime button floating outside the card.
  Widget _buildProgressCard(AsyncValue<ProgressSnapshot> progress) {
    return SectionCard(
      radius: AppTheme.radiusLG,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Динамика прогресса',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: AppTheme.colorTextPrimary,
            ),
          ),
          const SizedBox(height: 12),
          _buildPeriodToggle(),
          const SizedBox(height: 12),
          ProgressChartCard(
            days: _timePeriod,
            // `null` means "still loading"; a failed call renders the explicit
            // empty state instead of an empty frame.
            snapshot: progress.hasValue
                ? progress.requireValue
                : progress.hasError
                ? ProgressSnapshot(days: _timePeriod)
                : null,
            failed: progress.hasError,
            chrome: false,
          ),
        ],
      ),
    );
  }

  Widget _buildPeriodToggle() {
    Widget segment(int days, String label) {
      final selected = _timePeriod == days;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _timePeriod = days),
          child: Container(
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? AppTheme.colorSegmentActive : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: selected
                    ? AppTheme.colorAccentLime
                    : AppTheme.colorTextSecondary,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppTheme.colorBgRoot,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [segment(7, '7 дней'), segment(30, '30 дней')]),
    );
  }

  // ── offline queue banner ──────────────────────────────────────

  Widget _buildOfflineQueueBanner(HistoryLoad load) {
    final queued = load.trips.where((trip) => trip.isQueued).length;
    if (queued == 0) return const SizedBox();

    final failed = load.trips.where((trip) => trip.isFailed).length;
    final text = failed > 0
        ? 'Ожидают синхронизации: $queued · ошибок отправки: $failed'
        : 'Ожидают синхронизации: $queued';

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.colorAccentYellow.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(AppTheme.radiusMD),
          border: Border.all(
            color: AppTheme.colorAccentYellow.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.cloud_off,
              color: AppTheme.colorAccentYellow,
              size: 16,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.colorTextSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── trip list ─────────────────────────────────────────────────

  Widget _buildTripList(String userId, HistoryLoad load) {
    if (load.trips.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
        decoration: BoxDecoration(
          color: AppTheme.colorBgCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppTheme.colorBorderCard),
        ),
        child: Column(
          children: [
            Text(
              load.serverAvailable
                  ? 'Пока нет сохраненных поездок'
                  : 'Сервер недоступен — ${load.serverError ?? kHistoryNoData}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                color: AppTheme.colorTextSecondary,
              ),
            ),
            if (load.serverAvailable) ...[
              const SizedBox(height: 16),
              GestureDetector(
                onTap: () => context.go('/'),
                child: const Text(
                  'Начать поездку',
                  style: TextStyle(
                    fontSize: 14,
                    color: AppTheme.colorAccentLime,
                    decoration: TextDecoration.underline,
                    decorationColor: AppTheme.colorAccentLime,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < load.trips.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _buildTripRow(userId, load.trips[i]),
        ],
      ],
    );
  }

  Widget _buildTripRow(String userId, HistoryTrip trip) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: trip.isFailed
              ? AppTheme.colorAccentRed.withValues(alpha: 0.4)
              : AppTheme.colorBorderCard,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trip.savingsRub == null
                          ? '—'
                          : formatSavingsTwoDecimals(trip.savingsRub),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: AppTheme.colorTextPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _rowSubtitle(trip),
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppTheme.colorTextSecondary,
                      ),
                    ),
                    if (trip.isSynced == false) ...[
                      const SizedBox(height: 8),
                      _buildStatusBadge(trip),
                    ],
                  ],
                ),
              ),
              if (trip.isQueued)
                _buildStatusBadge(trip)
              else
                TextButton(
                  onPressed: () => _showTripDetails(userId, trip),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
                    minimumSize: const Size(44, 44),
                    foregroundColor: AppTheme.colorAccentLime,
                  ),
                  child: const Text(
                    'Подробнее',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
          if (trip.isFailed && trip.lastError != null) ...[
            const SizedBox(height: 8),
            Text(
              trip.lastError!,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.colorAccentRed,
              ),
            ),
          ],
          if (trip.isQueued) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _retry(userId, trip.sessionId),
                    child: const Text('Повторить отправку'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextButton(
                    onPressed: _busy
                        ? null
                        : () => _delete(userId, trip.sessionId),
                    child: const Text('Удалить'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// `22 декабря, 06:52 · 12,4 км · 25 мин` — date, then distance, then
  /// duration. A sub-minute trip renders in seconds, never `0 ч 00 мин`.
  String _rowSubtitle(HistoryTrip trip) {
    final parts = <String>[];
    if (trip.createdAt != null) parts.add(formatRuDateTime(trip.createdAt));
    if (trip.distanceKm != null) parts.add(formatDistanceKm(trip.distanceKm));
    if (trip.durationSeconds != null) {
      parts.add(formatTripDuration(trip.durationSeconds));
    }
    return parts.isEmpty ? kHistoryNoData : parts.join(' · ');
  }

  Widget _buildStatusBadge(HistoryTrip trip) {
    final failed = trip.isFailed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: (failed ? AppTheme.colorAccentRed : AppTheme.colorAccentYellow)
            .withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        failed ? 'Ошибка отправки' : 'Ожидает отправки',
        style: TextStyle(
          fontSize: 11,
          color: failed ? AppTheme.colorAccentRed : AppTheme.colorAccentYellow,
        ),
      ),
    );
  }

  // ── actions ───────────────────────────────────────────────────

  Future<void> _retry(String userId, String sessionId) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(retryQueuedTripProvider)(ref, sessionId);
      refreshHistoryProviders(ref);
      ref.invalidate(historyProvider(userId));
      ref.invalidate(dashboardSnapshotProvider(userId));
      ref.invalidate(dashboardProvider(userId));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(String userId, String sessionId) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(deleteQueuedTripProvider)(ref, sessionId);
      refreshHistoryProviders(ref);
      ref.invalidate(historyProvider(userId));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The «Подробнее» modal: title, date, amount, the 2×3 metric grid, the
  /// smoothness row, and an explicit `✕` — `details-modal-card` in the web.
  void _showTripDetails(String userId, HistoryTrip trip) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return SafeArea(
          top: false,
          child: Container(
            margin: const EdgeInsets.all(16),
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
            decoration: BoxDecoration(
              color: AppTheme.colorBgModal,
              borderRadius: BorderRadius.circular(AppTheme.radiusXL),
              border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.09)),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Подробнее',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Закрыть',
                        icon: const Icon(Icons.close, size: 20),
                        color: AppTheme.colorTextSecondary,
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  Text(
                    formatRuDateTime(trip.createdAt),
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.colorTextSecondary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Center(
                    child: Text(
                      trip.savingsRub == null
                          ? '—'
                          : formatSavingsTwoDecimals(trip.savingsRub),
                      style: const TextStyle(
                        fontSize: 46,
                        height: 1.1,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      trip.savingsRub == null
                          ? 'Данные поездки сохранены'
                          : 'Расчётная экономия на топливе\n'
                                'относительно базового лихача',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: AppTheme.colorTextSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  TripMetricGrid(cells: _detailCells(trip)),
                  const SizedBox(height: 16),
                  _buildSmoothnessRow(trip),
                  if (trip.isQueued) ...[
                    const SizedBox(height: 16),
                    if (trip.isFailed && trip.lastError != null) ...[
                      Text(
                        trip.lastError!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppTheme.colorAccentRed,
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: LimeButton(
                            label: 'Повторить отправку',
                            onPressed: () {
                              Navigator.pop(context);
                              _retry(userId, trip.sessionId);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              Navigator.pop(context);
                              _delete(userId, trip.sessionId);
                            },
                            child: const Text('Удалить'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// The six Figma tiles. A metric the server did not send is `—`, not `0`.
  List<(String, String)> _detailCells(HistoryTrip trip) {
    // When the server says the style metrics were not captured, harsh counts
    // are not "zero events" — they are unknown.
    final styleKnown = trip.styleMetricsAvailable != false;
    String count(int? value) {
      if (!styleKnown || value == null) return '—';
      return '$value';
    }

    return [
      ('Резкие старты', count(trip.harshAccelCount)),
      ('Резкие торможения', count(trip.harshBrakeCount)),
      ('Время в пробках', _idleLabel(trip)),
      ('Неровности', count(trip.roadAnomaliesCount)),
      ('Дистанция', formatDistanceKm(trip.distanceKm)),
      ('Время поездки', formatTripDuration(trip.durationSeconds)),
    ];
  }

  String _idleLabel(HistoryTrip trip) {
    if (trip.idleMinutes != null) return '${trip.idleMinutes} мин';
    final ratio = trip.idleRatio;
    final duration = trip.durationSeconds;
    if (ratio == null || duration == null) return '—';
    return '${(ratio * duration / 60).round()} мин';
  }

  Widget _buildSmoothnessRow(HistoryTrip trip) {
    final score = trip.smoothScore;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCell,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          // Both sides are Flexible: a 44px-wide screen with a three-digit
          // score would otherwise overflow the row instead of shrinking the
          // label.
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
              score == null ? '— / 100' : '$score / 100',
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
}
