import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shopkeeper/utils/scan_sound_helper.dart';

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
  State<InlineBarcodeScannerBox> createState() => _InlineBarcodeScannerBoxState();
}

class _InlineBarcodeScannerBoxState extends State<InlineBarcodeScannerBox> {
  final MobileScannerController _controller = MobileScannerController();
  String? _lastCode;
  DateTime? _lastScanTime;
  bool _isClosing = false;

  Future<void> _closeScanner() async {
    if (_isClosing) return;
    _isClosing = true;

    try {
      await _controller.stop();
    } catch (_) {}

    if (mounted) {
      widget.onClose?.call();
    }
  }

  @override
  void dispose() {
    unawaited(_controller.stop());
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_isClosing) return;

    final String? code = capture.barcodes.firstOrNull?.rawValue?.trim();
    if (code == null || code.isEmpty) return;

    final DateTime now = DateTime.now();
    final bool isSameCodeTooSoon = _lastCode == code &&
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
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(
              controller: _controller,
              onDetect: _onDetect,
            ),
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
                      onPressed: () => _controller.toggleTorch(),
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