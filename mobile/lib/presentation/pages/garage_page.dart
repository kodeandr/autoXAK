import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/vehicle_catalog.dart';
import '../../providers/auth_provider.dart';
import '../../providers/vehicle_provider.dart';
import '../widgets/app_bottom_nav_bar.dart';
import '../widgets/car_illustration.dart';
import '../widgets/figma_kit.dart';
import '../widgets/privacy_policy_link.dart';
import '../widgets/theme.dart';
import 'dashboard_page.dart' show formatDecimal;

/// Body/chassis options, exactly the values `static/setup.html` submits.
const List<({String value, String label})> kBodyTypes = [
  (value: 'crossover', label: 'Кроссовер'),
  (value: 'sedan', label: 'Седан'),
  (value: 'hatchback', label: 'Хэтчбек'),
  (value: 'wagon', label: 'Универсал'),
  (value: 'suv', label: 'Внедорожник'),
  (value: 'coupe', label: 'Купе'),
  (value: 'minivan', label: 'Минивэн'),
];

const List<({String value, String label})> kTransmissions = [
  (value: 'DCT', label: 'Роботизированная'),
  (value: 'AT', label: 'Автоматическая'),
  (value: 'CVT', label: 'Вариатор'),
  (value: 'MT', label: 'Механическая'),
];

const List<({String value, String label})> kDrivetrains = [
  (value: 'FWD', label: 'Передний'),
  (value: 'AWD', label: 'Полный'),
  (value: 'RWD', label: 'Задний'),
];

const List<({String value, String label})> kFuelTypes = [
  (value: 'gasoline', label: 'Бензин'),
  (value: 'diesel', label: 'Дизель'),
  (value: 'unknown', label: 'Не указано'),
];

/// Mass ladder from the web form — values are pre-validated for the wire profile.
const List<double> kMassOptions = [
  1100,
  1200,
  1300,
  1400,
  1500,
  1600,
  1700,
  1800,
  1900,
  2000,
  2200,
  2500,
];

const List<double> kEngineOptions = [
  1.2,
  1.4,
  1.5,
  1.6,
  1.8,
  2.0,
  2.4,
  2.5,
  3.0,
  3.5,
];

/// Garage — registry catalog + manual synthesis, both persisted for real.
class GaragePage extends ConsumerStatefulWidget {
  const GaragePage({super.key});

  @override
  ConsumerState<GaragePage> createState() => _GaragePageState();
}

class _GaragePageState extends ConsumerState<GaragePage> {
  int _currentTab = 0; // 0 = registry, 1 = manual
  bool _saving = false;

  /// The Figma garage is two screens: an overview (the current car, with the
  /// tab bar) and the edit form (no tab bar). `false` is the overview.
  bool _editing = false;

  // Registry cascade.
  String? _makeId;
  String? _modelId;
  String? _trimId;

  // Manual tab.
  final _nameController = TextEditingController();
  String _bodyType = 'crossover';
  double _massKg = 1600;
  double _engineL = 1.5;
  String _drivetrain = 'AWD';
  String _transmission = 'DCT';
  String _fuelType = 'gasoline';

  final _registryFuelController = TextEditingController();
  final _manualFuelController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    _registryFuelController.dispose();
    _manualFuelController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider).asData?.value;

    if (session == null) {
      return const Scaffold(body: Center(child: Text('Требуется вход')));
    }

    return Scaffold(
      backgroundColor: AppTheme.colorBgRoot,
      // The edit screen keeps its save CTA pinned above the system bar; the
      // overview leaves its own button in the scroll body, as in the Figma.
      body: _editing
          ? _buildEditScreen(session.userId)
          : _buildOverviewScreen(session.userId),
    );
  }

  // ── Step 1: garage overview ───────────────────────────────────

  Widget _buildOverviewScreen(String userId) {
    return Column(
      children: [
        Expanded(
          child: SafeArea(
            bottom: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 20),
              children: [
                const Text(
                  'Гараж',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: AppTheme.colorTextPrimary,
                  ),
                ),
                const SizedBox(height: 36),
                _buildCurrentCarCard(userId),
                const SizedBox(height: 20),
                LimeButton(
                  label: 'Изменить автомобиль',
                  height: 54,
                  onPressed: () => setState(() => _editing = true),
                ),
              ],
            ),
          ),
        ),
        const AppBottomNavBar(active: AppTab.garage),
      ],
    );
  }

  Widget _buildCurrentCarCard(String userId) {
    final vehicle = ref.watch(vehicleDisplayProvider(userId));
    final name = vehicle.asData?.value?.carName ?? 'Мой автомобиль';

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 350),
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 26),
      decoration: BoxDecoration(
        color: AppTheme.colorBgCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusLG),
        border: Border.all(color: AppTheme.colorBorderCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Текущий автомобиль',
            style: TextStyle(fontSize: 14, color: AppTheme.colorTextSecondary),
          ),
          SizedBox(
            height: 210,
            child: Center(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // The disc is the Figma's 176px; shrink it only when the
                  // card is genuinely narrower than that.
                  final disc = constraints.maxWidth < 196
                      ? constraints.maxWidth
                      : 176.0;
                  final carWidth = constraints.maxWidth < 276
                      ? constraints.maxWidth
                      : 276.0;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      CarIllustrationDisc(diameter: disc),
                      CarIllustration(width: carWidth),
                    ],
                  );
                },
              ),
            ),
          ),
          Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 28,
              height: 1.2,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              color: AppTheme.colorTextPrimary,
            ),
          ),
        ],
      ),
    );
  }

  // ── Step 2: edit vehicle ──────────────────────────────────────

  Widget _buildEditScreen(String userId) {
    return Column(
      children: [
        Expanded(
          child: SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _saving
                          ? null
                          : () => setState(() => _editing = false),
                      icon: const Icon(Icons.arrow_back, size: 18),
                      label: const Text('Назад'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.colorTextPrimary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 6,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Изменить автомобиль',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      color: AppTheme.colorTextPrimary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  _buildTabSwitcher(),
                  const SizedBox(height: 22),
                  if (_currentTab == 0) _buildRegistryTab() else _buildManualTab(),
                  const SizedBox(height: 24),
                  const Center(child: PrivacyPolicyLink()),
                ],
              ),
            ),
          ),
        ),
        // Fixed save CTA, above the Android system bar.
        Container(
          decoration: const BoxDecoration(
            color: AppTheme.colorBgRoot,
            border: Border(top: BorderSide(color: AppTheme.colorBorderCard)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: LimeButton(
                label: 'Сохранить',
                height: 54,
                onPressed: _saving ? null : () => _save(userId),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// `segmented-control`: a `#1C1E22` track, the selected half a `#2A2D34`
  /// pill with lime text.
  Widget _buildTabSwitcher() {
    Widget tab(int index, String label) => Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _saving ? null : () => setState(() => _currentTab = index),
        child: Container(
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _currentTab == index
                ? AppTheme.colorSegmentActive
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: _currentTab == index
                  ? AppTheme.colorAccentLime
                  : AppTheme.colorTextSecondary,
            ),
          ),
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.colorSegmentTrack,
        borderRadius: BorderRadius.circular(AppTheme.radiusMD),
        border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.05)),
      ),
      child: Row(children: [tab(0, 'Из реестра'), tab(1, 'Вручную')]),
    );
  }

  // ── Registry tab ──────────────────────────────────────────────

  Widget _buildRegistryTab() {
    final catalog = ref.watch(vehicleCatalogProvider);

    return catalog.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, stackTrace) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Каталог сейчас недоступен. Можно добавить автомобиль вручную '
            'или повторить загрузку.',
            style: TextStyle(fontSize: 13, color: AppTheme.colorTextSecondary),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => ref.invalidate(vehicleCatalogProvider),
            child: const Text('Повторить'),
          ),
        ],
      ),
      data: (data) {
        if (data.trims.isEmpty) {
          return const Text(
            'Каталог пуст. Добавьте автомобиль вручную.',
            style: TextStyle(fontSize: 13, color: AppTheme.colorTextSecondary),
          );
        }
        _syncSelection(data);
        return _buildRegistryForm(data);
      },
    );
  }

  /// Bind the cascade to the loaded catalog so the form can never sit in an
  /// impossible state (a trim without its make or model).
  ///
  /// Mutating state during build is not allowed, so the defaults are applied
  /// through a post-frame callback; the widget renders the derived values
  /// directly in the meantime.
  void _syncSelection(VehicleCatalog catalog) {
    final makeId = _makeId ?? catalog.trims.first.makeId;
    final models = catalog.modelsFor(makeId);
    final modelId =
        _modelId ??
        (models.isEmpty ? null : catalog.modelIdOf(makeId, models.first));
    final trims = modelId == null
        ? const <CatalogTrim>[]
        : catalog.trimsFor(makeId, modelId);
    final trimId = trims.any((t) => t.id == _trimId)
        ? _trimId
        : (trims.isEmpty ? null : trims.first.id);

    if (makeId == _makeId && modelId == _modelId && trimId == _trimId) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _makeId = makeId;
        _modelId = modelId;
        _trimId = trimId;
      });
    });
  }

  /// The trim currently selected, with the same first-option defaults the form
  /// renders. Shared by the form and the save path so they cannot disagree.
  CatalogTrim? _derivedTrim(VehicleCatalog catalog) {
    final makeId = _makeId ?? catalog.trims.first.makeId;
    final models = catalog.modelsFor(makeId);
    final modelId =
        _modelId ??
        (models.isEmpty ? null : catalog.modelIdOf(makeId, models.first));
    final trims = modelId == null
        ? const <CatalogTrim>[]
        : catalog.trimsFor(makeId, modelId);
    final trimId = trims.any((t) => t.id == _trimId)
        ? _trimId
        : (trims.isEmpty ? null : trims.first.id);
    return catalog.trimById(trimId ?? '');
  }

  Widget _buildRegistryForm(VehicleCatalog catalog) {
    final makeId = _makeId ?? catalog.trims.first.makeId;
    final makeLabel = catalog.trims.firstWhere((t) => t.makeId == makeId).make;
    final models = catalog.modelsFor(makeId);
    final modelId =
        _modelId ??
        (models.isEmpty ? null : catalog.modelIdOf(makeId, models.first));
    final trims = modelId == null
        ? const <CatalogTrim>[]
        : catalog.trimsFor(makeId, modelId);
    final selected = _derivedTrim(catalog);
    final trimId = selected?.id;
    final registryFuel = selected?.baseCityFuelRateL100km;
    // The model dropdown shows the human name; its value is that same name so
    // `models.contains(value)` stays meaningful for the shared field widget.
    final modelName = selected?.model ?? (models.isEmpty ? '—' : models.first);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _DropdownField<String>(
          label: 'Марка',
          value: makeLabel,
          options: catalog.makes,
          optionLabel: (value) => value,
          onChanged: (value) {
            final newMakeId = catalog.makeIdOf(value);
            if (newMakeId == null) return;
            setState(() {
              // Changing the make invalidates both the model and the trim.
              _makeId = newMakeId;
              final nextModels = catalog.modelsFor(newMakeId);
              _modelId = nextModels.isEmpty
                  ? null
                  : catalog.modelIdOf(newMakeId, nextModels.first);
              final nextTrims = _modelId == null
                  ? const <CatalogTrim>[]
                  : catalog.trimsFor(newMakeId, _modelId!);
              _trimId = nextTrims.isEmpty ? null : nextTrims.first.id;
              _registryFuelController.clear();
            });
          },
        ),
        const SizedBox(height: 16),
        _DropdownField<String>(
          label: 'Модель',
          value: modelName,
          options: models.isEmpty ? const ['—'] : models,
          optionLabel: (value) => value,
          onChanged: (value) {
            if (models.isEmpty) return;
            final newModelId = catalog.modelIdOf(makeId, value);
            if (newModelId == null) return;
            setState(() {
              // Changing the model invalidates the trim.
              _modelId = newModelId;
              final nextTrims = catalog.trimsFor(makeId, newModelId);
              _trimId = nextTrims.isEmpty ? null : nextTrims.first.id;
              _registryFuelController.clear();
            });
          },
        ),
        const SizedBox(height: 16),
        _DropdownField<String>(
          label: 'Модификация',
          value: trimId ?? '—',
          options: trims.isEmpty
              ? const ['—']
              : [for (final trim in trims) trim.id],
          optionLabel: (id) => catalog.trimById(id)?.trim ?? id,
          onChanged: (id) {
            if (trims.isEmpty) return;
            setState(() {
              _trimId = id;
              _registryFuelController.clear();
            });
          },
        ),
        const SizedBox(height: 16),
        _FuelField(
          controller: _registryFuelController,
          hint: registryFuel == null
              ? 'Из паспорта автомобиля'
              : 'Из паспорта: ${formatDecimal(registryFuel)}',
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }

  // ── Manual tab ────────────────────────────────────────────────

  Widget _buildManualTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _TextField(
          label: 'Название автомобиля',
          hint: '1–12 символов',
          controller: _nameController,
          maxLength: 12,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        _DropdownField<String>(
          label: 'Тип кузова',
          // The value is always the wire code: a localized label here would
          // never match `options` and `safeValue` would silently reset the
          // selection to the first entry.
          value: _bodyType,
          options: [for (final item in kBodyTypes) item.value],
          optionLabel: (value) => _labelOf(kBodyTypes, value),
          onChanged: (value) => setState(() => _bodyType = value),
        ),
        const SizedBox(height: 16),
        _DropdownField<double>(
          label: 'Снаряженная масса, кг',
          value: _massKg,
          options: kMassOptions,
          optionLabel: (value) => formatDecimal(value, decimals: 0),
          onChanged: (value) => setState(() => _massKg = value),
        ),
        const SizedBox(height: 16),
        _DropdownField<double>(
          label: 'Объём двигателя, л',
          value: _engineL,
          options: kEngineOptions,
          optionLabel: (value) => '${formatDecimal(value)} л',
          onChanged: (value) => setState(() => _engineL = value),
        ),
        const SizedBox(height: 16),
        _DropdownField<String>(
          label: 'Привод',
          value: _drivetrain,
          options: [for (final item in kDrivetrains) item.value],
          optionLabel: (value) => _labelOf(kDrivetrains, value),
          onChanged: (value) => setState(() => _drivetrain = value),
        ),
        const SizedBox(height: 16),
        _DropdownField<String>(
          label: 'Коробка передач',
          value: _transmission,
          options: [for (final item in kTransmissions) item.value],
          optionLabel: (value) => _labelOf(kTransmissions, value),
          onChanged: (value) => setState(() => _transmission = value),
        ),
        const SizedBox(height: 16),
        _DropdownField<String>(
          label: 'Топливо',
          value: _fuelType,
          options: [for (final item in kFuelTypes) item.value],
          optionLabel: (value) => _labelOf(kFuelTypes, value),
          onChanged: (value) => setState(() => _fuelType = value),
        ),
        const SizedBox(height: 16),
        _FuelField(
          controller: _manualFuelController,
          hint: 'Из паспорта автомобиля',
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }

  String _labelOf(List<({String value, String label})> options, String value) {
    for (final option in options) {
      if (option.value == value) return option.label;
    }
    return value;
  }

  /// Parse the fuel field the way a Russian keyboard types it.
  ///
  /// iOS (and most Russian Android layouts) produce `8,7` for the decimal
  /// separator, which `double.tryParse` rejects. `null` means the input is not
  /// a usable rate — the caller turns that into a visible error.
  static double? _parseFuel(String raw) {
    final value = double.tryParse(raw.trim().replaceAll(',', '.'));
    if (value == null || value.isNaN || value.isInfinite) return null;
    if (value <= 0 || value > 100) return null;
    return value;
  }

  // ── Save ──────────────────────────────────────────────────────

  Future<void> _save(String userId) async {
    final message = _currentTab == 0
        ? await _saveRegistry(userId)
        : await _saveManual(userId);
    if (!mounted) return;

    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    // A successful save returns to the overview, where the new name shows.
    setState(() => _editing = false);
  }

  /// Returns an error message, or `null` when everything persisted.
  Future<String?> _saveRegistry(String userId) async {
    final catalog = ref.read(vehicleCatalogProvider).asData?.value;
    final trim = catalog == null ? null : _derivedTrim(catalog);
    if (trim == null) {
      return catalog == null || catalog.trims.isEmpty
          ? 'Каталог пуст. Добавьте автомобиль вручную.'
          : 'Выберите марку и модель автомобиля из списка.';
    }
    // The passport rate is a default only while the field is untouched. Once
    // the user typed something, junk or an out-of-range value is their error
    // to see — silently swapping in the passport figure would hide it.
    final raw = _registryFuelController.text.trim();
    final double fuel;
    if (raw.isEmpty) {
      final passport = trim.baseCityFuelRateL100km;
      if (passport == null) {
        return 'Укажите городской расход больше 0 и до 100 л/100 км.';
      }
      fuel = passport;
    } else {
      final typed = _parseFuel(raw);
      if (typed == null) {
        return 'Расход: укажите число от 0 до 100 л/100 км (например, 8,7).';
      }
      fuel = typed;
    }

    return _persist(
      userId,
      (repo) => repo.saveRegistryVehicle(
        userId,
        RegistryVehicleSelection(
          trimId: trim.id,
          fullName: trim.fullName,
          make: trim.make,
          model: trim.model,
          fuelConsumptionL100Km: fuel,
          massKg: trim.curbWeightKg,
          displacementL: trim.engineDisplacementL,
          transmission: trim.transmissionType,
          fuelType: 'unknown',
        ),
      ),
    );
  }

  Future<String?> _saveManual(String userId) async {
    final name = _nameController.text.trim();
    if (name.isEmpty || name.runes.length > 12) {
      return 'Название: от 1 до 12 символов';
    }
    final fuel = _parseFuel(_manualFuelController.text);
    if (fuel == null) {
      return 'Расход: укажите число от 0 до 100 л/100 км (например, 8,7).';
    }

    return _persist(
      userId,
      (repo) => repo.saveManualVehicle(
        userId,
        ManualVehicleInput(
          name: name,
          bodyType: _bodyType,
          transmission: _transmission,
          drivetrain: _drivetrain,
          massKg: _massKg,
          displacementL: _engineL,
          fuelType: _fuelType,
          fuelConsumptionL100Km: fuel,
        ),
      ),
    );
  }

  Future<String?> _persist(
    String userId,
    Future<Object?> Function(VehicleRepository repo) action,
  ) async {
    setState(() => _saving = true);
    try {
      await ref.read(vehicleProvider.notifier).saveVehicle(userId, (
        repo,
      ) async {
        await action(repo);
        // The notifier expects the persisted row back for its state.
        return (await repo.getVehicle(userId))!;
      });
      // The notifier already invalidated the cockpit providers on success.
      return null;
    } on VehicleSaveException catch (error) {
      // A partial save still wrote the local row — refresh what is real.
      ref.invalidate(vehicleDisplayProvider(userId));
      return error.message;
    } catch (error) {
      return 'Не удалось сохранить автомобиль. Проверьте соединение и повторите.';
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

// ────────────────────────────────────────────────────────────────
// Small form widgets shared by both tabs
// ────────────────────────────────────────────────────────────────

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: AppTheme.colorTextPrimary,
      ),
    ),
  );
}

/// The `split-select` field: a 54px `#1C1E22` box with the subtle hairline,
/// the value on the left and a chevron box on the right.
class _DropdownField<T> extends StatelessWidget {
  final String label;
  final T value;
  final List<T> options;
  final String Function(T value) optionLabel;
  final ValueChanged<T> onChanged;

  const _DropdownField({
    required this.label,
    required this.value,
    required this.options,
    required this.optionLabel,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final safeValue = options.contains(value) ? value : options.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FieldLabel(label),
        Container(
          height: 54,
          padding: const EdgeInsets.only(left: 16, right: 4),
          decoration: BoxDecoration(
            color: AppTheme.colorBgCard,
            borderRadius: BorderRadius.circular(AppTheme.radiusMD),
            border: Border.all(color: AppTheme.colorBorderSubtle),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: safeValue,
              isExpanded: true,
              isDense: true,
              borderRadius: BorderRadius.circular(AppTheme.radiusMD),
              dropdownColor: AppTheme.colorDropdownBg,
              icon: const Icon(
                Icons.keyboard_arrow_down,
                color: AppTheme.colorTextPrimary,
              ),
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w400,
                color: AppTheme.colorTextPrimary,
              ),
              onChanged: (selected) {
                if (selected != null) onChanged(selected);
              },
              items: [
                for (final option in options)
                  DropdownMenuItem(
                    value: option,
                    child: Text(
                      optionLabel(option),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TextField extends StatelessWidget {
  final String label;
  final String hint;
  final TextEditingController controller;
  final int? maxLength;
  final ValueChanged<String>? onChanged;

  const _TextField({
    required this.label,
    required this.hint,
    required this.controller,
    this.maxLength,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FieldLabel(label),
        TextField(
          controller: controller,
          maxLength: maxLength,
          onChanged: onChanged,
          style: const TextStyle(fontSize: 16),
          decoration: InputDecoration(hintText: hint, counterText: ''),
        ),
      ],
    );
  }
}

class _FuelField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;

  const _FuelField({
    required this.controller,
    required this.hint,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FieldLabel('Городской расход, л/100 км'),
        TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: onChanged,
          style: const TextStyle(fontSize: 16),
          decoration: InputDecoration(hintText: hint),
        ),
        const SizedBox(height: 6),
        const Text(
          'Используется для расчётной экономии',
          style: TextStyle(fontSize: 12, color: AppTheme.colorTextSecondary),
        ),
      ],
    );
  }
}
