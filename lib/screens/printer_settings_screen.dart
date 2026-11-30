import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Chooses how this device prints receipts and runs a test print.
class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  late PrinterSettings _settings;
  late final TextEditingController _host;
  late final TextEditingController _port;
  List<BluetoothInfo> _paired = const [];
  bool _loadingPaired = false;
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  ReceiptPrinter get _printer => ReceiptPrinter.instance;

  @override
  void initState() {
    super.initState();
    _settings = PrinterSettingsStore.current;
    _host = TextEditingController(text: _settings.host);
    _port = TextEditingController(text: '${_settings.port}');
    if (_settings.mode == PrinterMode.bluetooth) _loadPaired();
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  PrinterSettings get _edited => _settings.copyWith(
    host: _host.text.trim(),
    port: int.tryParse(_port.text.trim()) ?? 9100,
  );

  Future<void> _loadPaired() async {
    if (!_printer.bluetoothSupported) return;
    setState(() => _loadingPaired = true);
    try {
      final List<BluetoothInfo> list = await _printer.pairedPrinters();
      if (!mounted) return;
      setState(() => _paired = list);
    } catch (e) {
      if (!mounted) return;
      _show('Could not list Bluetooth devices: $e', error: true);
    } finally {
      if (mounted) setState(() => _loadingPaired = false);
    }
  }

  void _show(String message, {bool error = false}) {
    setState(() {
      _message = message;
      _messageIsError = error;
    });
  }

  String? _validate(PrinterSettings s) {
    if (s.mode == PrinterMode.network) {
      if (s.host.isEmpty) return 'Enter the printer\'s IP address.';
      if (!RegExp(r'^[A-Za-z0-9.\-]+$').hasMatch(s.host)) {
        return 'The IP address or host name looks wrong.';
      }
      if (s.port < 1 || s.port > 65535) return 'Port must be 1–65535.';
    }
    if (s.mode == PrinterMode.bluetooth && s.bluetoothAddress.isEmpty) {
      return 'Choose a paired Bluetooth printer.';
    }
    return null;
  }

  Future<void> _save() async {
    final PrinterSettings s = _edited;
    final String? problem = _validate(s);
    if (problem != null) {
      _show(problem, error: true);
      return;
    }
    await PrinterSettingsStore.save(s);
    if (!mounted) return;
    _show('Printer settings saved.');
  }

  Future<void> _test() async {
    final PrinterSettings s = _edited;
    final String? problem = _validate(s);
    if (problem != null) {
      _show(problem, error: true);
      return;
    }
    setState(() => _busy = true);
    final PrintResult result = await _printer.printTest(s);
    if (!mounted) return;
    setState(() => _busy = false);
    _show(result.message, error: !result.success);
  }

  Widget _modeTile(
    PrinterMode mode,
    String title,
    String subtitle, {
    bool enabled = true,
  }) {
    return RadioListTile<PrinterMode>(
      value: mode,
      enabled: enabled,
      title: Text(title),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
      contentPadding: EdgeInsets.zero,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(title: const Text('Receipt printer')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _TileCard(
                  padding: const EdgeInsets.all(12),
                  child: RadioGroup<PrinterMode>(
                    groupValue: _settings.mode,
                    onChanged: (m) {
                      if (m == null) return;
                      setState(() => _settings = _settings.copyWith(mode: m));
                      if (m == PrinterMode.bluetooth && _paired.isEmpty) {
                        _loadPaired();
                      }
                    },
                    child: Column(
                      children: [
                        _modeTile(
                          PrinterMode.system,
                          'System printer / PDF',
                          'Any installed printer, USB printers on Windows, '
                              'or save as PDF.',
                        ),
                        _modeTile(
                          PrinterMode.bluetooth,
                          'Bluetooth thermal printer',
                          _printer.bluetoothSupported
                              ? 'Pair the printer in Android Bluetooth settings first.'
                              : 'Available in the Android app.',
                          enabled: _printer.bluetoothSupported,
                        ),
                        _modeTile(
                          PrinterMode.network,
                          'Network thermal printer (Wi-Fi / LAN)',
                          _printer.networkSupported
                              ? 'ESC/POS printer with an IP address (port 9100).'
                              : 'Not available in a web browser.',
                          enabled: _printer.networkSupported,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (_settings.mode == PrinterMode.bluetooth)
                  _TileCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Paired printers',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Refresh',
                              onPressed: _loadingPaired ? null : _loadPaired,
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                          ],
                        ),
                        if (_loadingPaired)
                          const LinearProgressIndicator()
                        else if (_paired.isEmpty)
                          Text(
                            'No paired devices found. Pair the printer in '
                            'Android Settings → Bluetooth, then refresh.',
                            style: TextStyle(fontSize: 12, color: p.textMuted),
                          )
                        else
                          RadioGroup<String>(
                            groupValue: _settings.bluetoothAddress,
                            onChanged: (address) {
                              final BluetoothInfo? d = _paired
                                  .where((x) => x.macAdress == address)
                                  .firstOrNull;
                              if (d == null) return;
                              setState(
                                () => _settings = _settings.copyWith(
                                  bluetoothAddress: d.macAdress,
                                  bluetoothName: d.name,
                                ),
                              );
                            },
                            child: Column(
                              children: [
                                for (final BluetoothInfo d in _paired)
                                  RadioListTile<String>(
                                    value: d.macAdress,
                                    title: Text(
                                      d.name.isEmpty ? 'Unnamed' : d.name,
                                    ),
                                    subtitle: Text(d.macAdress),
                                    contentPadding: EdgeInsets.zero,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_settings.mode == PrinterMode.network)
                  _TileCard(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: _host,
                            keyboardType: TextInputType.url,
                            decoration: const InputDecoration(
                              labelText: 'Printer IP address',
                              hintText: '192.168.1.50',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _port,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Port',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_settings.mode != PrinterMode.system)
                  const SizedBox(height: 12),
                _TileCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Paper width',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<PaperWidth>(
                        segments: const [
                          ButtonSegment(
                            value: PaperWidth.mm58,
                            label: Text('58 mm'),
                          ),
                          ButtonSegment(
                            value: PaperWidth.mm80,
                            label: Text('80 mm'),
                          ),
                        ],
                        selected: {_settings.paper},
                        onSelectionChanged: (v) => setState(
                          () => _settings = _settings.copyWith(paper: v.first),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _settings.autoPrint,
                        onChanged: (v) => setState(
                          () => _settings = _settings.copyWith(autoPrint: v),
                        ),
                        title: const Text('Print automatically after a sale'),
                      ),
                      Row(
                        children: [
                          const Expanded(child: Text('Copies')),
                          IconButton(
                            onPressed: _settings.copies > 1
                                ? () => setState(
                                    () => _settings = _settings.copyWith(
                                      copies: _settings.copies - 1,
                                    ),
                                  )
                                : null,
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          Text('${_settings.copies}'),
                          IconButton(
                            onPressed: _settings.copies < 5
                                ? () => setState(
                                    () => _settings = _settings.copyWith(
                                      copies: _settings.copies + 1,
                                    ),
                                  )
                                : null,
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_message != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _message!,
                    style: TextStyle(
                      color: _messageIsError ? p.danger : p.success,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _test,
                        icon: _busy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.print_outlined),
                        label: const Text('Test print'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _busy ? null : _save,
                        child: const Text('Save'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A [SurfaceCard] whose list tiles show their tap ripples (ListTile paints
/// on the nearest Material, which the card's background would otherwise hide).
class _TileCard extends StatelessWidget {
  const _TileCard({required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: padding ?? const EdgeInsets.all(12),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}
