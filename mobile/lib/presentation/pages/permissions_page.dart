import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:go_router/go_router.dart';
import '../widgets/theme.dart';

/// Permissions page — step-by-step permission onboarding modal
class PermissionsSheet extends StatefulWidget {
  const PermissionsSheet({super.key});

  @override
  State<PermissionsSheet> createState() => _PermissionsSheetState();
}

class _PermissionsSheetState extends State<PermissionsSheet> {
  late Map<Permission, PermissionStatus> _statuses;
  bool _loadingPermissions = true;

  @override
  void initState() {
    super.initState();
    _initializePermissions();
  }

  Future<void> _initializePermissions() async {
    final permissions = [
      Permission.location,
      Permission.locationAlways,
      Permission.locationWhenInUse,
      if (Theme.of(context).platform == TargetPlatform.android)
        Permission.notification,
    ];

    final statuses = await Future.wait(
      permissions.map((p) => p.request()),
    );

    setState(() {
      _statuses = Map.fromIterables(permissions, statuses);
      _loadingPermissions = false;
    });
  }

  Future<void> _requestPermission(Permission permission) async {
    final status = await permission.request();
    setState(() {
      _statuses[permission] = status;
    });
  }

  bool _allRequiredPermissionsSatisfied() {
    final locationGranted = _statuses[Permission.location]?.isGranted ??
        _statuses[Permission.locationWhenInUse]?.isGranted ??
        false;
    return locationGranted;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      appBar: AppBar(
        title: const Text('Permissions'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
      ),
      body: _loadingPermissions
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Enable Location Tracking',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'To start recording your trips, we need access to your location.',
                      style: TextStyle(
                        fontSize: 14,
                        color: AppTheme.colorTextSecondary,
                      ),
                    ),
                    const SizedBox(height: 24),
                    _buildPermissionTile(
                      title: 'Background Location',
                      subtitle: 'Required for trip recording',
                      status: _statuses[Permission.locationAlways] ??
                          _statuses[Permission.location] ??
                          PermissionStatus.denied,
                      onTap: () => _requestPermission(Permission.location),
                    ),
                    const SizedBox(height: 12),
                    _buildPermissionTile(
                      title: 'Motion & Sensors',
                      subtitle: 'Detects harsh braking and acceleration',
                      status: PermissionStatus.granted,
                      onTap: null,
                    ),
                    const SizedBox(height: 12),
                    if (Theme.of(context).platform == TargetPlatform.android)
                      _buildPermissionTile(
                        title: 'Notifications',
                        subtitle: 'Trip alerts and summaries',
                        status: _statuses[Permission.notification] ??
                            PermissionStatus.denied,
                        onTap: () =>
                            _requestPermission(Permission.notification),
                      ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _allRequiredPermissionsSatisfied()
                            ? () {
                                context.pop();
                                context.push('/active_trip');
                              }
                            : null,
                        child: const Text('Continue to Trip'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildPermissionTile({
    required String title,
    required String subtitle,
    required PermissionStatus status,
    required VoidCallback? onTap,
  }) {
    final isGranted = status.isGranted;
    final isDenied = status.isDenied;
    final isPermanentlyDenied = status.isPermanentlyDenied;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.colorBgCard,
          borderRadius: BorderRadius.circular(AppTheme.radiusMD),
          border: Border.all(color: AppTheme.colorBorderCard),
        ),
        child: Row(
          children: [
            Icon(
              isGranted
                  ? Icons.check_circle
                  : isPermanentlyDenied
                      ? Icons.block
                      : Icons.info,
              color: isGranted
                  ? AppTheme.colorAccentGreen
                  : isPermanentlyDenied
                      ? AppTheme.colorAccentRed
                      : AppTheme.colorAccentYellow,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.colorTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (isDenied || isPermanentlyDenied)
              TextButton(
                onPressed: onTap,
                child: const Text('Grant'),
              )
            else if (isGranted)
              const Icon(Icons.check, color: AppTheme.colorAccentGreen),
          ],
        ),
      ),
    );
  }
}
