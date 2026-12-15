import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/time_format.dart';
import 'package:shopkeeper/widgets/clearable_text_field.dart';
import 'package:shopkeeper/widgets/setup_steps.dart';

/// First-run store setup, also used later to edit the store details
/// (pass `isEditing: true`, e.g. from the profile page).
class StoreProfileSetupScreen extends StatefulWidget {
  const StoreProfileSetupScreen({super.key, this.isEditing = false});

  final bool isEditing;

  @override
  State<StoreProfileSetupScreen> createState() =>
      _StoreProfileSetupScreenState();
}

class _StoreProfileSetupScreenState extends State<StoreProfileSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _prefix;
  late final TextEditingController _address;
  late final TextEditingController _phone;
  late final TextEditingController _vat;
  late final TextEditingController _returnDays;
  late final TextEditingController _tax;

  /// Product prices already include the tax (on by default).
  bool _taxIncluded = true;
  bool _noReturns = false;
  late final TextEditingController _discount;
  late String _selectedCurrency;
  late TimeFormat _timeFormat;
  bool _saving = false;

  /// Why the owner landed here (e.g. signed in with a Google account that
  /// has no store yet).
  final String? _notice = AppFlow.instance.takeNotice();

  @override
  void initState() {
    super.initState();
    final StoreProfile profile = StoreProfileState.current;
    // A brand-new store starts with empty shop fields; a saved draft (coming
    // back from a later setup step, or after a restart) keeps what was typed.
    final bool fresh = !profile.setupComplete && profile.updatedAt == null;
    String pick(String value) => fresh ? '' : value;

    _name = TextEditingController(text: pick(profile.name));
    _prefix = TextEditingController(
      text: StoreProfile.cleanPrefix(pick(profile.receiptPrefix)),
    );
    _address = TextEditingController(text: pick(profile.address));
    _phone = TextEditingController(text: pick(profile.phone));
    _vat = TextEditingController(text: pick(profile.vatNumber));
    _returnDays = TextEditingController(text: '${profile.returnDays}');
    _tax = TextEditingController(text: _formatNumber(profile.taxPercent));
    _discount = TextEditingController(
      text: _formatNumber(profile.defaultDiscountPercent),
    );
    _selectedCurrency = profile.currencyCode;
    _timeFormat = profile.timeFormat;
    _taxIncluded = profile.taxIncluded;
    _noReturns = profile.noReturns;
  }

  static String _formatNumber(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  String? _validatePercent(String? value) {
    final String text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final double? v = double.tryParse(text);
    if (v == null || v < 0 || v > 100) return 'Enter 0 – 100';
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);

    final String name = _name.text.trim();
    final String typed = StoreProfile.cleanPrefix(_prefix.text);
    final String prefix = typed.isEmpty
        ? StoreProfile.prefixFromName(name)
        : typed;

    final StoreProfile updated = StoreProfileState.current.copyWith(
      name: name,
      receiptPrefix: prefix,
      address: _address.text.trim(),
      phone: _phone.text.trim(),
      vatNumber: _vat.text.trim(),
      returnDays: int.tryParse(_returnDays.text.trim()) ?? 15,
      taxPercent: double.tryParse(_tax.text.trim()) ?? 0.0,
      taxIncluded: _taxIncluded,
      noReturns: _noReturns,
      defaultDiscountPercent: double.tryParse(_discount.text.trim()) ?? 0.0,
      currencyCode: _selectedCurrency,
      timeFormat: _timeFormat,
    );

    if (widget.isEditing) {
      await AppData.instance.saveStoreProfile(updated);
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Store details saved.')));
      if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);
      return;
    }

    // New store: the details are saved as a draft and Firebase setup comes
    // next; only the sign-in step finishes the setup.
    final String route = await AppFlow.instance.saveStoreDetails(updated);
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pushNamedAndRemoveUntil(route, (_) => false);
  }

  Future<void> _backToSignIn() async {
    await AppFlow.instance.signOut();
    if (!mounted) return;
    Navigator.of(context)
        .pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
  }

  Widget _gap() => const SizedBox(height: 14);

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String? signedInEmail = AuthService.instance.currentUser?.email;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.isEditing,
        title: Text(
          widget.isEditing ? 'Edit store details' : 'Set up your store',
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!widget.isEditing) ...[
                      const SetupSteps(current: 1),
                      const SizedBox(height: 14),
                      if (_notice != null) ...[
                        SurfaceCard(
                          color: p.warning.withValues(alpha: 0.10),
                          borderColor: p.warning.withValues(alpha: 0.4),
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                color: p.warning,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _notice,
                                  style: TextStyle(color: p.textPrimary),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                    ],
                    if (!widget.isEditing) ...[
                      Text(
                        'These details appear on receipts and across the app. '
                        'You can change them later from the Profile tab.',
                        style: TextStyle(fontSize: 13, color: p.textMuted),
                      ),
                      if (signedInEmail != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Signed in as $signedInEmail',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: p.primary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                    ],
                    SurfaceCard(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          CustomTexts.titleText(title: 'Store'),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _name,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              labelText: 'Store name *',
                            ),
                            validator: (v) => (v ?? '').trim().isEmpty
                                ? 'Please enter your store name'
                                : null,
                          ),
                          _gap(),
                          TextFormField(
                            controller: _prefix,
                            textCapitalization: TextCapitalization.characters,
                            maxLength: StoreProfile.maxPrefixLength,
                            maxLengthEnforcement: MaxLengthEnforcement.enforced,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp('[A-Za-z0-9]'),
                              ),
                              LengthLimitingTextInputFormatter(
                                StoreProfile.maxPrefixLength,
                              ),
                              // Shown as it will be printed: upper case.
                              TextInputFormatter.withFunction(
                                (_, value) => value.copyWith(
                                  text: value.text.toUpperCase(),
                                ),
                              ),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Shop prefix (max 2)',
                              hintText: 'e.g. TS. Empty = your initials',
                              helperText: 'Starts every receipt number, e.g. TS011226-…',
                            ),
                            validator: (v) =>
                                (v ?? '').trim().length >
                                    StoreProfile.maxPrefixLength
                                ? 'At most 2 letters or digits'
                                : null,
                          ),
                          const SizedBox(height: 4),
                          ClearableTextField(
                            controller: _address,
                            labelText: 'Address',
                          ),
                          _gap(),
                          ClearableTextField(
                            controller: _phone,
                            keyboardType: TextInputType.phone,
                            labelText: 'Phone',
                          ),
                          _gap(),
                          ClearableTextField(
                            controller: _vat,
                            labelText: 'VAT / tax number',
                          ),
                          _gap(),
                          TextFormField(
                            key: const Key('return-days'),
                            controller: _returnDays,
                            // Kept (not cleared) while returns are off, so
                            // unticking brings the old period back.
                            enabled: !_noReturns,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Returns accepted within (days)',
                              helperText: '0 = no time limit',
                            ),
                          ),
                          CheckboxListTile(
                            key: const Key('no-returns'),
                            value: _noReturns,
                            onChanged: (v) =>
                                setState(() => _noReturns = v ?? false),
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: const Text('No returns accepted'),
                            subtitle: Text(
                              _noReturns
                                  ? 'Receipts say "No returns accepted."'
                                  : 'Receipts show the return period above.',
                              key: const Key('no-returns-help'),
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    SurfaceCard(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          CustomTexts.titleText(title: 'Currency'),
                          const SizedBox(height: 8),
                          Row(
                            children: Currencies.currencies.map((currency) {
                              final bool isSelected =
                                  _selectedCurrency == currency['code'];
                              return Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => setState(
                                      () => _selectedCurrency = currency['code']
                                          .toString(),
                                    ),
                                    child: Container(
                                      height: 65,
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? p.primary
                                            : p.surface,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: isSelected
                                              ? p.primary
                                              : p.border,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Text(
                                            currency['symbol'].toString(),
                                            style: TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.bold,
                                              color: isSelected
                                                  ? p.onPrimary
                                                  : p.primary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            currency['code'].toString(),
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: isSelected
                                                  ? p.onPrimary.withValues(
                                                      alpha: 0.8,
                                                    )
                                                  : p.textMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                          _gap(),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _tax,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  validator: _validatePercent,
                                  decoration: InputDecoration(
                                    labelText: 'Default tax %',
                                    hintText: 'eg: 20',
                                    suffixText: '%',
                                    suffixStyle: TextStyle(color: p.textMuted),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextFormField(
                                  controller: _discount,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  validator: _validatePercent,
                                  decoration: InputDecoration(
                                    labelText: 'Default discount %',
                                    hintText: 'eg: 5',
                                    suffixText: '%',
                                    suffixStyle: TextStyle(color: p.textMuted),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          CheckboxListTile(
                            key: const Key('tax-included'),
                            value: _taxIncluded,
                            onChanged: (v) =>
                                setState(() => _taxIncluded = v ?? true),
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: const Text(
                              'VAT / Tax included in product price',
                            ),
                            subtitle: Text(
                              _taxIncluded
                                  ? 'Prices already include tax. The total '
                                        'stays the same and receipts show '
                                        'the tax inside it, e.g. "VAT (20%) '
                                        'included".'
                                  : 'Tax is added on top of product prices '
                                        'at checkout.',
                              key: const Key('tax-included-help'),
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    SurfaceCard(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          CustomTexts.titleText(title: 'Time format'),
                          const SizedBox(height: 8),
                          SegmentedButton<TimeFormat>(
                            key: const Key('time-format'),
                            showSelectedIcon: false,
                            segments: [
                              for (final TimeFormat f in TimeFormat.values)
                                ButtonSegment(value: f, label: Text(f.code)),
                            ],
                            selected: {_timeFormat},
                            onSelectionChanged: (s) =>
                                setState(() => _timeFormat = s.single),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Receipts and the app show times like '
                            '${_timeFormat.time(DateTime(2000, 1, 1, 16, 17))}.',
                            key: const Key('time-format-help'),
                            style: TextStyle(fontSize: 12, color: p.textMuted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    ElevatedButton(
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              widget.isEditing
                                  ? 'Save changes'
                                  : 'Continue to Firebase setup',
                            ),
                    ),
                    if (!widget.isEditing)
                      TextButton(
                        onPressed: _saving ? null : _backToSignIn,
                        child: const Text('Back to sign in'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _prefix,
      _address,
      _phone,
      _vat,
      _returnDays,
      _tax,
      _discount,
    ]) {
      c.dispose();
    }
    super.dispose();
  }
}
