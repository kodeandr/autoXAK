import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../../providers/vehicle_provider.dart';
import '../widgets/theme.dart';

/// Garage page — vehicle management
class GaragePage extends ConsumerStatefulWidget {
  const GaragePage({super.key});

  @override
  ConsumerState<GaragePage> createState() => _GaragePageState();
}

class _GaragePageState extends ConsumerState<GaragePage> {
  int _currentScreen = 0; // 0 = view, 1 = edit
  int _currentTab = 0; // 0 = registry, 1 = manual
  String _selectedMake = 'Haval';
  String _selectedModel = 'Jolion';
  String _selectedTrim = '1.5T 4WD';
  double _fuelConsumption = 7.5;

  final _makeOptions = ['Haval', 'Toyota', 'BMW', 'Mercedes'];
  final _modelsByMake = {
    'Haval': ['Jolion', 'F7', 'H6'],
    'Toyota': ['Camry', 'Corolla', 'Prius'],
    'BMW': ['X3', '3 Series', '5 Series'],
    'Mercedes': ['E-Class', 'C-Class', 'GLE'],
  };
  final _trimsByModel = {
    'Jolion': ['1.5T 4WD', '1.5T 2WD', '2.0 4WD'],
    'F7': ['1.5T EcoBoost', '2.0T'],
  };

  final _customNameController = TextEditingController();
  final _customMassController = TextEditingController();
  final _customFuelController = TextEditingController();

  @override
  void dispose() {
    _customNameController.dispose();
    _customMassController.dispose();
    _customFuelController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);

    return authState.when(
      data: (session) {
        if (session == null) return const SizedBox();

        return Scaffold(
          backgroundColor: AppTheme.colorBgRoot,
          appBar: AppBar(
            title: const Text('Гараж'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => context.pop(),
            ),
          ),
          body: _currentScreen == 0
              ? _buildViewScreen(context)
              : _buildEditScreen(context, session.userId),
        );
      },
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        body: Center(child: Text('Не удалось загрузить данные')),
      ),
    );
  }

  Widget _buildViewScreen(BuildContext context) {
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(height: 20),
            Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                color: AppTheme.colorBgCard,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.directions_car,
                size: 60,
                color: AppTheme.colorAccentGreen,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Haval Jolion 1.5T 4WD',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '7.5 л/100км',
              style: TextStyle(
                fontSize: 14,
                color: AppTheme.colorTextSecondary,
              ),
            ),
            const SizedBox(height: 32),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => setState(() => _currentScreen = 1),
                child: const Text('Изменить автомобиль'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditScreen(BuildContext context, String userId) {
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTabSwitcher(),
            const SizedBox(height: 20),
            _currentTab == 0
                ? _buildRegistryTab()
                : _buildManualTab(),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => _saveVehicle(context, userId),
                child: const Text('Сохранить автомобиль'),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => setState(() => _currentScreen = 0),
                child: const Text('Отмена'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabSwitcher() {
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _currentTab = 0),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: _currentTab == 0
                        ? AppTheme.colorAccentLime
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
              child: Text(
                'Из реестра',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: _currentTab == 0
                      ? AppTheme.colorTextPrimary
                      : AppTheme.colorTextSecondary,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _currentTab = 1),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: _currentTab == 1
                        ? AppTheme.colorAccentLime
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
              child: Text(
                'Вручную',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: _currentTab == 1
                      ? AppTheme.colorTextPrimary
                      : AppTheme.colorTextSecondary,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRegistryTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildDropdownField('Марка', _selectedMake, _makeOptions, (value) {
          setState(() {
            _selectedMake = value;
            _selectedModel = _modelsByMake[value]?.first ?? '';
          });
        }),
        const SizedBox(height: 16),
        _buildDropdownField(
          'Модель',
          _selectedModel,
          _modelsByMake[_selectedMake] ?? [],
          (value) => setState(() => _selectedModel = value),
        ),
        const SizedBox(height: 16),
        _buildDropdownField(
          'Комплектация',
          _selectedTrim,
          _trimsByModel[_selectedModel] ?? [],
          (value) => setState(() => _selectedTrim = value),
        ),
        const SizedBox(height: 16),
        _buildNumberField(
          'Расход топлива (л/100км)',
          _fuelConsumption,
          (value) => setState(() => _fuelConsumption = value),
        ),
      ],
    );
  }

  Widget _buildManualTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTextField('Название', _customNameController),
        const SizedBox(height: 16),
        _buildDropdownField(
          'Тип кузова',
          'Седан',
          ['Седан', 'Внедорожник', 'Хэтчбек', 'Пикап'],
          (_) {},
        ),
        const SizedBox(height: 16),
        _buildTextField('Масса (кг)', _customMassController),
        const SizedBox(height: 16),
        _buildTextField('Объём двигателя (куб.см)', TextEditingController()),
        const SizedBox(height: 16),
        _buildDropdownField(
          'Коробка передач',
          'Автомат',
          ['Механика', 'Автомат', 'Вариатор'],
          (_) {},
        ),
        const SizedBox(height: 16),
        _buildTextField('Расход топлива (л/100км)', _customFuelController),
      ],
    );
  }

  Widget _buildDropdownField(
    String label,
    String value,
    List<String> options,
    Function(String) onChanged,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(height: 6),
        DropdownButton<String>(
          value: value,
          onChanged: (val) => onChanged(val ?? value),
          isExpanded: true,
          underline: Container(),
          items: options
              .map((v) => DropdownMenuItem(value: v, child: Text(v)))
              .toList(),
        ),
      ],
    );
  }

  Widget _buildTextField(String label, TextEditingController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: label,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNumberField(
    String label,
    double value,
    Function(double) onChanged,
  ) {
    final controller =
        TextEditingController(text: value.toStringAsFixed(1));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            color: AppTheme.colorTextSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          onChanged: (v) =>
              onChanged(double.tryParse(v) ?? value),
          decoration: InputDecoration(
            hintText: label,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _saveVehicle(BuildContext context, String userId) async {
    final repo = await ref.read(vehicleRepositoryProvider.future);
    if (!context.mounted) return;
    final fuel = _currentTab == 0 ? _fuelConsumption : double.tryParse(_customFuelController.text) ?? 7.5;

    if (!repo.validateFuelConsumption(fuel)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Расход топлива должен быть больше 0 и не больше 100 л/100км')),
      );
      return;
    }

    ref.read(vehicleProvider.notifier).saveVehicle(
      userId,
      'vehicle_${DateTime.now().millisecondsSinceEpoch}',
      {
        'make': _selectedMake,
        'model': _selectedModel,
        'year': DateTime.now().year,
        'fuel_consumption': fuel,
      },
    );

    setState(() => _currentScreen = 0);
  }
}
