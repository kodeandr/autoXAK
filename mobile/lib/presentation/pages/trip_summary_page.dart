import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/recovery_provider.dart';
import '../widgets/theme.dart';

/// Local completion is not a credit confirmation; server results arrive in Stage C.
class TripSummaryPage extends ConsumerWidget {
  final String? sessionId;
  const TripSummaryPage({super.key, this.sessionId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = sessionId;
    final trip = id == null ? null : ref.watch(localTripProvider(id));
    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      appBar: AppBar(
        title: const Text('Поездка завершена'),
        automaticallyImplyLeading: false,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 24),
            const Icon(
              Icons.save_outlined,
              size: 48,
              color: AppTheme.colorTextSecondary,
            ),
            const SizedBox(height: 16),
            if (trip == null)
              const Text('Поездка не найдена', textAlign: TextAlign.center)
            else
              trip.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, stack) =>
                    const Text('Не удалось прочитать сохранённую поездку'),
                data: (row) {
                  if (row == null) {
                    return const Text(
                      'Поездка не найдена',
                      textAlign: TextAlign.center,
                    );
                  }
                  final seconds = ((row.endedAtMs - row.startedAtMs) ~/ 1000)
                      .clamp(0, 1 << 31);
                  final duration =
                      '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
                  return Column(
                    children: [
                      Text(
                        row.status == 'SYNCED'
                            ? 'Поездка синхронизирована'
                            : 'Поездка сохранена на устройстве',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        row.status == 'SYNCED'
                            ? 'Результаты расчёта появятся после обновления.'
                            : 'Ожидает синхронизации. Экономия ещё не рассчитана и не зачислена.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppTheme.colorTextSecondary,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text('Время поездки: $duration'),
                      const SizedBox(height: 8),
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
                },
              ),
            const SizedBox(height: 32),
            ElevatedButton(
              onPressed: () => context.go('/'),
              child: const Text('На главный экран'),
            ),
          ],
        ),
      ),
    );
  }
}
