part of '../profile_screen.dart';

/// Appearance (light / dark / system) and the currency picker.
extension _ProfileAppearance on _ProfileScreenState {
  // ---------------------------------------------------------------------------
  // Appearance (light / dark / system)
  // ---------------------------------------------------------------------------

  Widget _buildAppearancePicker() {
    return _surfaceCard(
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: AppTheme.mode,
        builder: (context, mode, _) {
          return SizedBox(
            width: double.infinity,
            child: SegmentedButton<ThemeMode>(
              showSelectedIcon: false,
              // Labels shrink on narrow phones instead of breaking mid-word
              // ("Syste / m").
              segments: const <ButtonSegment<ThemeMode>>[
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.system,
                  icon: Icon(Icons.brightness_auto_outlined, size: 18),
                  label: _OneLine('System'),
                ),
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.light,
                  icon: Icon(Icons.light_mode_outlined, size: 18),
                  label: _OneLine('Light'),
                ),
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.dark,
                  icon: Icon(Icons.dark_mode_outlined, size: 18),
                  label: _OneLine('Dark'),
                ),
              ],
              selected: <ThemeMode>{mode},
              onSelectionChanged: (Set<ThemeMode> picked) {
                AppTheme.mode.value = picked.first;
              },
            ),
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Currency picker
  // ---------------------------------------------------------------------------

  Widget _buildCurrencyTile(int i) {
    final Map<dynamic, dynamic> entry = Currencies.currencies[i];
    final String symbol = entry['symbol']?.toString() ?? '';
    final String code = entry['code']?.toString() ?? '';
    final String name = _ProfileScreenState._currencyNames[code] ?? code;
    final bool isSelected = entry['isSelected'] == true;

    return Semantics(
      button: true,
      selected: isSelected,
      label: '$code $name',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: isSelected
              ? _primary.withValues(alpha: 0.10)
              : context.pal.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? _primary : context.pal.border,
            width: isSelected ? 1.6 : 1,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _selectCurrency(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSelected ? _primary : context.pal.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      symbol,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isSelected
                            ? context.pal.onPrimary
                            : context.pal.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          code,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isSelected
                                ? _primary
                                : context.pal.textPrimary,
                          ),
                        ),
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: context.pal.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isSelected)
                    Icon(Icons.check_circle, size: 18, color: _primary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCurrencyPicker() {
    return GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        mainAxisExtent: 66,
      ),
      children: List.generate(Currencies.currencies.length, _buildCurrencyTile),
    );
  }
}
