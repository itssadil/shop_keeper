import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shopkeeper/utils/scan_sound_helper.dart';
import 'package:shopkeeper/utils/scanner_settings.dart';

class InlineBarcodeScannerBox extends StatefulWidget {
  final double height;
  final ValueChanged<String> onBarcodeDetected;
  final VoidCallback? onClose;

  const InlineBarcodeScannerBox({
    super.key,
    this.height = 220,
    required this.onBarcodeDetected,
    this.onClose,
  });

  @override
  State<InlineBarcodeScannerBox> createState() =>
      _InlineBarcodeScannerBoxState();
}

class _InlineBarcodeScannerBoxState extends State<InlineBarcodeScannerBox> {
  /// Only made where the camera plugin exists: on Windows / Linux even
  /// creating one logs MissingPluginException / controllerUninitialized.
  final MobileScannerController? _controller = ScannerSettings.cameraSupported
      ? MobileScannerController()
      : null;
  String? _lastCode;
  DateTime? _lastScanTime;
  bool _isClosing = false;

  Future<void> _closeScanner() async {
    if (_isClosing) return;
    _isClosing = true;

    try {
      await _controller?.stop();
    } catch (_) {}

    if (mounted) {
      widget.onClose?.call();
    }
  }

  @override
  void dispose() {
    final MobileScannerController? c = _controller;
    if (c != null) {
      unawaited(c.stop().catchError((_) {}));
      unawaited(c.dispose().catchError((_) {}));
    }
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_isClosing) return;

    final String? code = capture.barcodes.firstOrNull?.rawValue?.trim();
    if (code == null || code.isEmpty) return;

    final DateTime now = DateTime.now();
    final bool isSameCodeTooSoon =
        _lastCode == code &&
        _lastScanTime != null &&
        now.difference(_lastScanTime!) < const Duration(milliseconds: 1200);

    if (isSameCodeTooSoon) return;

    _lastCode = code;
    _lastScanTime = now;

    ScanSoundHelper.playBeepFireAndForget();
    widget.onBarcodeDetected(code);
  }

  @override
  Widget build(BuildContext context) {
    final MobileScannerController? controller = _controller;
    if (controller == null) {
      return SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Card(
          key: const Key('scanner-unavailable'),
          child: Row(
            children: [
              const SizedBox(width: 16),
              const Icon(Icons.no_photography_outlined),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  "Camera scanning isn't available on this device. "
                  'Type the barcode or use a USB scanner.',
                ),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close),
                onPressed: _closeScanner,
              ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(controller: controller, onDetect: _onDetect),
            Positioned(
              top: 8,
              right: 8,
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: Colors.black54,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: const Icon(
                        Icons.flash_on,
                        color: Colors.white,
                        size: 18,
                      ),
                      onPressed: () => controller.toggleTorch(),
                    ),
                  ),
                  const SizedBox(width: 6),
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: Colors.black54,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white,
                        size: 18,
                      ),
                      onPressed: _closeScanner,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
