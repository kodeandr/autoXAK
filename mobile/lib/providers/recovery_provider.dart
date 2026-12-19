import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/datasources/local/app_database.dart';
import '../data/services/crash_recovery_manager.dart';
import 'auth_provider.dart';
import 'database_provider.dart';
import 'recording_provider.dart';

/// Cached once per authenticated session; rebuilding the dashboard does not open
/// another database or repeatedly finalize recordings.
final recoverableSessionProvider = FutureProvider<ActiveTripRow?>((ref) async {
  final session = ref.watch(authProvider).asData?.value;
  if (session == null) return null;
  final recording = ref.read(recordingSessionProvider);
  if (recording.userId == session.userId && recording.isRecording) return null;
  final database = await ref.watch(appDatabaseProvider.future);
  return CrashRecoveryManager(database)
      .checkForRecoverableSession(session.userId);
});

final localTripProvider = FutureProvider.family<PendingTripRow?, String>((
  ref,
  sessionId,
) async {
  final owner = ref.watch(authProvider).asData?.value?.userId;
  if (owner == null) return null;
  final database = await ref.watch(appDatabaseProvider.future);
  return database.getPendingTrip(sessionId, userId: owner);
});
