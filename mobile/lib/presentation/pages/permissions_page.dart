import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';
import '../../providers/recording_provider.dart';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:go_router/go_router.dart';

import '../../infrastructure/native/sensor_bridge.dart';
import '../widgets/theme.dart';

/// Permission checks never open system dialogs; requests require an explicit tap.
class PermissionsSheet extends ConsumerStatefulWidget {
  const PermissionsSheet({super.key});

  @override
  ConsumerState<PermissionsSheet> createState() => _PermissionsSheetState();
}

class _PermissionsSheetState extends ConsumerState<PermissionsSheet>
    with WidgetsBindingObserver {
  final Map<Permission, PermissionStatus> _statuses = {};
  bool _loadingPermissions = true;
  bool _busy = false;
  bool _ignoringBatteryOptimizations = false;
  int? _androidSdk;
  String? _error;

  /// Guards the "everything is already granted, skip the checklist" shortcut
  /// so a lifecycle resume cannot start a second trip.
  bool _autoStarted = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Permission get _motionPermission =>
      _isAndroid ? Permission.activityRecognition : Permission.sensors;

  List<Permission> get _permissions => [
    Permission.locationWhenInUse,
    Permission.locationAlways,
    _motionPermission,
    if (_isAndroid && (_androidSdk == null || _androidSdk! >= 33))
      Permission.notification,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadStatuses();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy && !_loadingPermissions) {
      _loadStatuses();
    }
  }

  Future<void> _loadStatuses({bool clearError = true}) async {
    if (_busy) return;
    setState(() {
      _loadingPermissions = true;
      if (clearError) _error = null;
    });
    try {
      if (_isAndroid) {
        _androidSdk = await SensorBridge.methodChannel.invokeMethod<int>(
          'getAndroidSdkVersion',
        );
      }
      final statuses = <Permission, PermissionStatus>{};
      for (final permission in _permissions) {
        statuses[permission] = await permission.status;
      }
      final ignoringBattery =
          !_isAndroid ||
          await SensorBridge.methodChannel.invokeMethod<bool>(
                'isIgnoringBatteryOptimizations',
              ) ==
              true;
      if (!mounted) return;
      setState(() {
        _statuses.addAll(statuses);
        _ignoringBatteryOptimizations = ignoringBattery;
      });
      // Nothing left to ask for: do not make the driver walk a checklist they
      // have already completed. Only auto-start once, and never while a
      // permission dialog could still be on screen.
      if (!_autoStarted && _allGranted && !_busy) {
        _autoStarted = true;
        if (mounted) await _startTrip();
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Не удалось проверить разрешения. Попробуйте ещё раз.',
        );
      }
    } finally {
      if (mounted) setState(() => _loadingPermissions = false);
    }
  }

  bool _granted(Permission permission) {
    final status = _statuses[permission];
    return status == PermissionStatus.granted ||
        (permission == Permission.notification &&
            status == PermissionStatus.provisional);
  }

  bool get _allGranted => _permissions.every(_granted);

  Future<bool> _explain(String title, String explanation) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(explanation),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Не сейчас'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Продолжить'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _requestPermission(
    Permission permission,
    String title,
    String explanation,
  ) async {
    if (_busy || _loadingPermissions) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_statuses[permission]?.isPermanentlyDenied == true ||
          _statuses[permission]?.isRestricted == true) {
        if (!await openAppSettings() && mounted) {
          setState(() => _error = 'Не удалось открыть настройки приложения.');
        }
      } else {
        if (!await _explain(title, explanation) || !mounted) return;
        final status = await permission.request();
        if (!mounted) return;
        setState(() {
          _statuses[permission] = status;
          if (status.isDenied) {
            _error =
                'Доступ не предоставлен. Разрешение можно запросить повторно.';
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Не удалось запросить разрешение. Попробуйте ещё раз или откройте настройки приложения.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _loadStatuses(clearError: false);
      }
    }
  }

  Future<void> _requestBatteryException() async {
    if (_busy || _loadingPermissions) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await _explain(
            'Работа в фоне',
            'Чтобы запись не прерывалась при выключенном экране, разрешите приложению работать без ограничений батареи. Это необязательно, но рекомендуется для длинных поездок.',
          ) ||
          !mounted) {
        return;
      }
      await SensorBridge.methodChannel.invokeMethod<void>(
        'requestIgnoreBatteryOptimizations',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Не удалось открыть настройки батареи. Уберите ограничения для приложения в настройках телефона.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _loadStatuses(clearError: false);
      }
    }
  }

  Future<void> _startTrip() async {
    final session = ref.read(authProvider).asData?.value;
    if (session == null) {
      context.go('/auth');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(recordingSessionProvider.notifier)
          .startTrip(userId: session.userId, carId: session.carId);
      if (mounted) context.go('/active_trip');
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Не удалось начать запись. Вернитесь на главный экран для восстановления.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final steps = [
      (
        Permission.locationWhenInUse,
        'Геолокация во время использования',
        'Нужна для записи маршрута и скорости. В системном окне выберите доступ во время использования приложения.',
      ),
      (
        Permission.locationAlways,
        'Фоновая геолокация «Всегда»',
        'Нужна для продолжения записи маршрута при выключенном экране. Разрешите доступ «Всегда» в системном окне или настройках геолокации приложения.',
      ),
      (
        _motionPermission,
        'Датчики движения',
        'Нужны для анализа ускорений, торможений и поворотов. Разрешите доступ к данным движения и физической активности.',
      ),
      if (_permissions.contains(Permission.notification))
        (
          Permission.notification,
          'Уведомления',
          'На устройствах с версией системы 13 и новее уведомление позволяет видеть, что запись поездки продолжается в фоне.',
        ),
    ];
    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      appBar: AppBar(
        title: const Text('Разрешения'),
        leading: IconButton(
          tooltip: 'Закрыть',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
      ),
      body: _loadingPermissions
          ? const Center(child: CircularProgressIndicator())
          // The Scaffold's body sits under the Android system bar; without the
          // bottom inset the last permission card is covered by ◁ ◯ ▢.
          : SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Подготовка к поездке',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Предоставьте разрешения по порядку. Системный запрос появится только после нажатия кнопки.',
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: const TextStyle(color: AppTheme.colorAccentRed),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _loadStatuses,
                      child: const Text('Проверить ещё раз'),
                    ),
                  ],
                  for (var i = 0; i < steps.length; i++) ...[
                    const SizedBox(height: 12),
                    _buildPermissionTile(
                      permission: steps[i].$1,
                      title: '${i + 1}. ${steps[i].$2}',
                      explanation: steps[i].$3,
                      enabled:
                          !_busy &&
                          steps.take(i).every((step) => _granted(step.$1)),
                    ),
                  ],
                  if (_isAndroid) ...[
                    const SizedBox(height: 12),
                    const Text('Работа без ограничений батареи'),
                    const Text(
                      'Рекомендуется для непрерывной записи при выключенном экране.',
                    ),
                    TextButton(
                      onPressed:
                          !_busy &&
                              _allGranted &&
                              !_ignoringBatteryOptimizations
                          ? _requestBatteryException
                          : null,
                      child: Text(
                        _ignoringBatteryOptimizations
                            ? 'Ограничения батареи отключены'
                            : 'Отключить оптимизацию батареи',
                      ),
                    ),
                  ],
                  if (_busy) const LinearProgressIndicator(),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: !_busy && _allGranted ? _startTrip : null,
                      child: const Text('Перейти к поездке'),
                    ),
                  ),
                ],
              ),
            ),
          ),
    );
  }

  Widget _buildPermissionTile({
    required Permission permission,
    required String title,
    required String explanation,
    required bool enabled,
  }) {
    final status = _statuses[permission];
    final granted = _granted(permission);
    final needsSettings =
        status?.isPermanentlyDenied == true || status?.isRestricted == true;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            explanation,
            style: const TextStyle(color: AppTheme.colorTextSecondary),
          ),
          if (granted)
            const Text(
              'Доступ разрешён',
              style: TextStyle(color: AppTheme.colorAccentGreen),
            )
          else ...[
            if (needsSettings)
              const Text(
                'Доступ ограничен в настройках. Измените разрешение в настройках приложения.',
              ),
            if (!enabled && !_busy)
              const Text('Сначала предоставьте предыдущее разрешение.'),
            TextButton(
              onPressed: enabled
                  ? () => _requestPermission(permission, title, explanation)
                  : null,
              child: Text(needsSettings ? 'Открыть настройки' : 'Разрешить'),
            ),
          ],
        ],
      ),
    );
  }
}
