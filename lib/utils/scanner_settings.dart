import 'package:flutter/foundation.dart';
import 'package:shopkeeper/services/local_store.dart';

/// How this device scans barcodes.
///
/// A physical (USB / Bluetooth "keyboard wedge") POS scanner always works.
/// The camera scanner (mobile_scanner) is a per-device choice in Profile:
/// on by default on phones and in the browser, off on desktops. Windows
/// and Linux have no camera scanner, so it stays off there and the camera
/// is never started.
class ScannerSettings {
  ScannerSettings._();

  static final ValueNotifier<bool> camera = ValueNotifier(false);

  /// Test hook for [cameraSupported].
  @visibleForTesting
  static bool? debugCameraSupported;

  /// mobile_scanner works on Android, iOS, macOS and the web.
  static bool get cameraSupported =>
      debugCameraSupported ??
      (kIsWeb ||
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  static bool get _desktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  /// The camera scan buttons are shown and the camera may start.
  static bool get cameraEnabled => cameraSupported && camera.value;

  /// Reads this device's choice (after LocalStore is ready).
  static void load() {
    final bool? saved = LocalStore.instance.isReady
        ? LocalStore.instance.cameraScanner
        : null;
    camera.value = cameraSupported && (saved ?? !_desktop);
  }

  static Future<void> setCamera(bool on) async {
    camera.value = cameraSupported && on;
    await LocalStore.instance.setCameraScanner(on);
  }
}
