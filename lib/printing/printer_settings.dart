import 'package:flutter/foundation.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/services/local_store.dart';

/// How receipts are printed on this device.
enum PrinterMode {
  /// The system print dialog (any installed printer, USB printers on
  /// Windows, "Save as PDF", AirPrint, Android print services).
  system,

  /// A paired Bluetooth thermal printer (Android).
  bluetooth,

  /// A thermal printer on the shop's Wi-Fi/LAN (raw TCP, usually port 9100).
  network,
}

@immutable
class PrinterSettings {
  const PrinterSettings({
    this.mode = PrinterMode.system,
    this.paper = PaperWidth.mm80,
    this.bluetoothAddress = '',
    this.bluetoothName = '',
    this.host = '',
    this.port = 9100,
    this.autoPrint = false,
    this.copies = 1,
  });

  final PrinterMode mode;
  final PaperWidth paper;
  final String bluetoothAddress;
  final String bluetoothName;
  final String host;
  final int port;

  /// Print the receipt automatically after each completed sale.
  final bool autoPrint;
  final int copies;

  /// A printer has been chosen for the selected mode.
  bool get isConfigured => switch (mode) {
    PrinterMode.system => true,
    PrinterMode.bluetooth => bluetoothAddress.isNotEmpty,
    PrinterMode.network => host.trim().isNotEmpty,
  };

  String get description => switch (mode) {
    PrinterMode.system => 'System printer / PDF',
    PrinterMode.bluetooth =>
      bluetoothAddress.isEmpty
          ? 'Bluetooth printer (not chosen)'
          : 'Bluetooth: ${bluetoothName.isEmpty ? bluetoothAddress : bluetoothName}',
    PrinterMode.network =>
      host.isEmpty ? 'Network printer (not set)' : 'Network: $host:$port',
  };

  PrinterSettings copyWith({
    PrinterMode? mode,
    PaperWidth? paper,
    String? bluetoothAddress,
    String? bluetoothName,
    String? host,
    int? port,
    bool? autoPrint,
    int? copies,
  }) => PrinterSettings(
    mode: mode ?? this.mode,
    paper: paper ?? this.paper,
    bluetoothAddress: bluetoothAddress ?? this.bluetoothAddress,
    bluetoothName: bluetoothName ?? this.bluetoothName,
    host: host ?? this.host,
    port: port ?? this.port,
    autoPrint: autoPrint ?? this.autoPrint,
    copies: copies ?? this.copies,
  );

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'paper': paper.name,
    'bluetoothAddress': bluetoothAddress,
    'bluetoothName': bluetoothName,
    'host': host,
    'port': port,
    'autoPrint': autoPrint,
    'copies': copies,
  };

  factory PrinterSettings.fromJson(Map<String, dynamic> json) {
    T pick<T extends Enum>(List<T> values, dynamic raw, T fallback) =>
        values.firstWhere((v) => v.name == raw, orElse: () => fallback);
    return PrinterSettings(
      mode: pick(PrinterMode.values, json['mode'], PrinterMode.system),
      paper: pick(PaperWidth.values, json['paper'], PaperWidth.mm80),
      bluetoothAddress: json['bluetoothAddress']?.toString() ?? '',
      bluetoothName: json['bluetoothName']?.toString() ?? '',
      host: json['host']?.toString() ?? '',
      port: (json['port'] as num?)?.toInt() ?? 9100,
      autoPrint: json['autoPrint'] == true,
      copies: ((json['copies'] as num?)?.toInt() ?? 1).clamp(1, 5),
    );
  }
}

/// Printer settings are per device (each till has its own printer), so they
/// are stored locally and never synced.
class PrinterSettingsStore {
  PrinterSettingsStore._();

  static const String _key = 'printer.settings.v1';

  static final ValueNotifier<PrinterSettings> notifier = ValueNotifier(
    const PrinterSettings(),
  );

  static PrinterSettings get current => notifier.value;

  static void load() {
    final dynamic json = LocalStore.instance.readJson(_key);
    if (json is Map<String, dynamic>) {
      notifier.value = PrinterSettings.fromJson(json);
    }
  }

  static Future<void> save(PrinterSettings settings) async {
    notifier.value = settings;
    await LocalStore.instance.writeJson(_key, settings.toJson());
  }
}
