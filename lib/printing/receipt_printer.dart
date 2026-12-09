import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:printing/printing.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/network_printer.dart';
import 'package:shopkeeper/printing/pdf_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/printing/web_print.dart';

/// Outcome of a print attempt, with a message for a snackbar.
class PrintResult {
  const PrintResult.ok(this.message) : success = true;
  const PrintResult.failed(this.message) : success = false;

  final bool success;
  final String message;
}

/// Prints receipts with whatever printer this device is set up for.
class ReceiptPrinter {
  ReceiptPrinter._();
  static final ReceiptPrinter instance = ReceiptPrinter._();

  /// Bluetooth printing is only implemented by the plugin on Android/iOS.
  bool get bluetoothSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool get networkSupported => networkPrintingSupported;

  bool _busy = false;

  /// True while a print job is being prepared or sent.
  bool get busy => _busy;

  /// Runs one print job at a time: a second tap on Print (or another print)
  /// while one is still going is turned away instead of printing the
  /// receipt twice, one under the other.
  @visibleForTesting
  Future<PrintResult> exclusive(Future<PrintResult> Function() job) async {
    if (_busy) {
      return const PrintResult.failed(
        'Already printing. Wait for it to finish.',
      );
    }
    _busy = true;
    try {
      return await job();
    } finally {
      _busy = false;
    }
  }

  /// Prints an already built receipt (the one shown on screen), with the
  /// number of copies from Printer settings. Never throws.
  Future<PrintResult> printReceipt(
    ReceiptData data, {
    String jobName = 'receipt',
    PrinterSettings? settings,
  }) => exclusive(
    () => _printReceipt(data, jobName: jobName, settings: settings),
  );

  /// Prints any receipt-shaped document (e.g. the end-of-day report).
  Future<PrintResult> printData(
    ReceiptData data, {
    String jobName = 'Report',
    PrinterSettings? settings,
  }) => exclusive(() => _printData(data, jobName: jobName, settings: settings));

  /// Prints [copies] barcode labels with this device's printer. Never
  /// throws.
  Future<PrintResult> printLabels(
    BarcodeLabel label, {
    int copies = 1,
    PrinterSettings? settings,
  }) =>
      exclusive(() => _printLabels(label, copies: copies, settings: settings));

  /// Prints a short test page to check the connection.
  Future<PrintResult> printTest(PrinterSettings s) =>
      exclusive(() => _printTest(s));

  /// Prints [sale]. Never throws; failures come back as [PrintResult].
  Future<PrintResult> printSale(
    Map sale, {
    PrinterSettings? settings,
    double? amountTendered,
    String fallbackPaymentMethod = 'Cash',
  }) async {
    return printReceipt(
      ReceiptData.fromSale(
        sale,
        amountTendered: amountTendered,
        fallbackPaymentMethod: fallbackPaymentMethod,
      ),
      jobName: sale['receiptNumber']?.toString() ?? 'receipt',
      settings: settings,
    );
  }

  /// Prints an already built receipt (the one shown on screen), with the
  /// number of copies from Printer settings. Never throws.
  Future<PrintResult> _printReceipt(
    ReceiptData data, {
    String jobName = 'receipt',
    PrinterSettings? settings,
  }) async {
    final PrinterSettings s = settings ?? PrinterSettingsStore.current;
    try {
      switch (s.mode) {
        case PrinterMode.system:
          return await _printSystem(data, s, jobName, copies: s.copies);
        case PrinterMode.bluetooth:
          return await _printBluetooth(buildEscPosReceipt(data, s.paper), s);
        case PrinterMode.network:
          return await _printNetwork(buildEscPosReceipt(data, s.paper), s);
      }
    } catch (e) {
      return PrintResult.failed('Printing failed: $e');
    }
  }

  /// Prints any receipt-shaped document (e.g. the end-of-day report).
  Future<PrintResult> _printData(
    ReceiptData data, {
    String jobName = 'Report',
    PrinterSettings? settings,
  }) async {
    final PrinterSettings s = settings ?? PrinterSettingsStore.current;
    try {
      switch (s.mode) {
        case PrinterMode.system:
          return await _printSystem(data, s, jobName);
        case PrinterMode.bluetooth:
          return await _printBluetooth(
            buildEscPosReceipt(data, s.paper),
            s.copyWith(copies: 1),
          );
        case PrinterMode.network:
          return await _printNetwork(
            buildEscPosReceipt(data, s.paper),
            s.copyWith(copies: 1),
          );
      }
    } catch (e) {
      return PrintResult.failed('Printing failed: $e');
    }
  }

  /// Prints [copies] barcode labels with this device's printer. Never
  /// throws.
  Future<PrintResult> _printLabels(
    BarcodeLabel label, {
    int copies = 1,
    PrinterSettings? settings,
  }) async {
    final PrinterSettings s = (settings ?? PrinterSettingsStore.current)
        .copyWith(copies: 1);
    final int n = copies.clamp(1, BarcodeLabel.maxCopies);
    try {
      switch (s.mode) {
        case PrinterMode.system:
          // Laid out for the page the dialog picks (a roll's printable
          // width, or real size and upright on A4/Letter).
          final bool printed = webPrintSupported
              ? await _printLabelsWeb(label, n, s.paper)
              : await Printing.layoutPdf(
                  name: 'Barcode ${label.barcode}',
                  onLayout: (format) => buildPdfLabels(
                    label,
                    copies: n,
                    paper: s.paper,
                    target: format,
                  ),
                );
          return printed
              ? PrintResult.ok(
                  '$n barcode label${n == 1 ? '' : 's'} sent to the printer.',
                )
              : const PrintResult.failed('Printing was cancelled.');
        case PrinterMode.bluetooth:
          return await _printBluetooth(
            buildEscPosLabels(label, copies: n, paper: s.paper),
            s,
          );
        case PrinterMode.network:
          return await _printNetwork(
            buildEscPosLabels(label, copies: n, paper: s.paper),
            s,
          );
      }
    } catch (e) {
      return PrintResult.failed('Printing failed: $e');
    }
  }

  /// Lets the user save or share barcode labels as a PDF file.
  Future<void> shareLabelsPdf(BarcodeLabel label, {int copies = 1}) async {
    final Uint8List pdf = await buildPdfLabels(
      label,
      copies: copies,
      paper: PrinterSettingsStore.current.paper,
    );
    await Printing.sharePdf(
      bytes: pdf,
      filename: 'barcode-${label.barcode}.pdf',
    );
  }

  /// Prints a short test page to check the connection.
  Future<PrintResult> _printTest(PrinterSettings s) async {
    final ReceiptData sample = ReceiptData.fromSale({
      'receiptNumber': 'TEST',
      'completedAt': DateTime.now(),
      'items': [
        {'name': 'Test item', 'price': 1.0, 'quantity': 1},
      ],
      'subtotal': 1.0,
      'tax': 0.0,
      'grandTotal': 1.0,
      'amountTendered': 1.0,
      'receiptBarcode': '123456789012',
    });
    try {
      switch (s.mode) {
        case PrinterMode.system:
          return await _printSystem(sample, s, 'Printer test');
        case PrinterMode.bluetooth:
          return await _printBluetooth(buildEscPosReceipt(sample, s.paper), s);
        case PrinterMode.network:
          return await _printNetwork(buildEscPosReceipt(sample, s.paper), s);
      }
    } catch (e) {
      return PrintResult.failed('Test print failed: $e');
    }
  }

  /// Opens the system print dialog with a PDF preview.
  Future<PrintResult> _printSystem(
    ReceiptData data,
    PrinterSettings s,
    String jobName, {
    int copies = 1,
  }) async {
    // Laid out for the page the dialog picks, so nothing falls off the
    // right edge of a roll and A4 prints at real size.
    // The web prints an HTML page: Chrome often showed the PDF route's
    // hidden frame as a blank print preview.
    if (webPrintSupported) {
      final bool ok = await printHtmlPage(
        PrintHtml.receipt(data, s.paper, copies: copies),
        title: jobName,
      );
      return ok
          ? const PrintResult.ok('Receipt sent to the print dialog.')
          : const PrintResult.failed('Could not open the print dialog.');
    }
    final bool printed = await Printing.layoutPdf(
      name: jobName,
      onLayout: (format) =>
          buildPdfReceipt(data, paper: s.paper, target: format, copies: copies),
    );
    return printed
        ? const PrintResult.ok('Receipt sent to the printer.')
        : const PrintResult.failed('Printing was cancelled.');
  }

  /// Barcode labels on the web: an HTML page (membership cards as images of
  /// their PDF pages, which keeps their artwork).
  Future<bool> _printLabelsWeb(
    BarcodeLabel label,
    int copies,
    PaperWidth paper,
  ) async {
    if (label.card == null) {
      return printHtmlPage(
        PrintHtml.labels(label, copies, paper),
        title: 'Barcode ${label.barcode}',
      );
    }
    final Uint8List pdf = await buildPdfLabels(label, paper: paper);
    final List<String> pages = [];
    await for (final PdfRaster r in Printing.raster(pdf, dpi: 300)) {
      final String png = base64Encode(await r.toPng());
      pages.add('data:image/png;base64,$png');
    }
    return printHtmlPage(
      PrintHtml.images('Membership card ${label.barcode}', [
        for (int i = 0; i < copies; i++) ...pages,
      ], paper),
      title: 'Membership card ${label.barcode}',
    );
  }

  /// Lets the user save or share [data] (the receipt shown on screen) as a
  /// PDF file.
  Future<void> sharePdf(ReceiptData data, {String fileName = 'receipt'}) async {
    final PrinterSettings s = PrinterSettingsStore.current;
    final Uint8List pdf = await buildPdfReceipt(data, paper: s.paper);
    await Printing.sharePdf(bytes: pdf, filename: '$fileName.pdf');
  }

  Future<PrintResult> _printBluetooth(
    Uint8List bytes,
    PrinterSettings s,
  ) async {
    if (!bluetoothSupported) {
      return const PrintResult.failed(
        'Bluetooth printers work in the Android app only.',
      );
    }
    if (s.bluetoothAddress.isEmpty) {
      return const PrintResult.failed(
        'Choose a Bluetooth printer in Printer settings first.',
      );
    }
    if (!await PrintBluetoothThermal.isPermissionBluetoothGranted) {
      return const PrintResult.failed(
        'Allow "Nearby devices" (Bluetooth) permission for Shopkeeper.',
      );
    }
    if (!await PrintBluetoothThermal.bluetoothEnabled) {
      return const PrintResult.failed('Turn Bluetooth on and try again.');
    }
    if (!await PrintBluetoothThermal.connectionStatus) {
      final bool connected = await PrintBluetoothThermal.connect(
        macPrinterAddress: s.bluetoothAddress,
      );
      if (!connected) {
        return PrintResult.failed(
          'Could not connect to ${s.bluetoothName.isEmpty ? 'the printer' : s.bluetoothName}. '
          'Check it is on and paired.',
        );
      }
    }
    for (int i = 0; i < s.copies; i++) {
      final bool ok = await PrintBluetoothThermal.writeBytes(bytes);
      if (!ok) {
        return const PrintResult.failed('The printer did not accept the data.');
      }
    }
    return const PrintResult.ok('Receipt printed.');
  }

  Future<PrintResult> _printNetwork(Uint8List bytes, PrinterSettings s) async {
    if (!networkSupported) {
      return const PrintResult.failed(
        'Network printers can\'t be reached from a web browser.',
      );
    }
    if (s.host.trim().isEmpty) {
      return const PrintResult.failed(
        'Enter the printer\'s IP address in Printer settings first.',
      );
    }
    for (int i = 0; i < s.copies; i++) {
      await sendToNetworkPrinter(s.host.trim(), s.port, bytes);
    }
    return const PrintResult.ok('Receipt printed.');
  }

  /// Paired Bluetooth printers (Android).
  Future<List<BluetoothInfo>> pairedPrinters() async {
    if (!bluetoothSupported) return const [];
    return PrintBluetoothThermal.pairedBluetooths;
  }
}
