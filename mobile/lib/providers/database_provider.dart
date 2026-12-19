import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/datasources/local/app_database.dart';

/// One lazy connection for all repositories, recording, recovery and sync.
final appDatabaseProvider = FutureProvider<AppDatabase>((ref) async {
  final database = AppDatabase();
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    unawaited(database.close());
  });
  await database.db;
  if (disposed) throw StateError('Database provider disposed while opening');
  return database;
});
