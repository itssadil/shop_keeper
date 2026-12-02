import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/utils/scanner_settings.dart';
import 'package:shopkeeper/widgets/inline_barcode_scanner_box.dart';

/// Windows / Linux have no camera plugin: the scanner box must not start
/// one (that logged MissingPluginException / controllerUninitialized).
void main() {
  tearDown(() => ScannerSettings.debugCameraSupported = null);

  testWidgets('no camera plugin: a message instead, no errors', (tester) async {
    ScannerSettings.debugCameraSupported = false;
    bool closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InlineBarcodeScannerBox(
            onBarcodeDetected: (_) {},
            onClose: () => closed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('scanner-unavailable')), findsOneWidget);
    expect(find.textContaining("isn't available"), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    // Removing it disposes nothing that was never made.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(tester.takeException(), isNull);
  });
}
