import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

class ScanSoundHelper {
  static final AudioPlayer _player = AudioPlayer();
  static bool _configured = false;

  static Future<void> _ensureConfigured() async {
    if (_configured) return;
    _configured = true;
    await _player.setReleaseMode(ReleaseMode.stop);
  }

  static Future<void> playBeep() async {
    try {
      await _ensureConfigured();
      await _player.stop();
      await _player.play(AssetSource('sounds/scanner_beep.mp3'));
    } catch (_) {
      // Avoid breaking barcode scanning if audio fails on a device.
    }
  }

  static void playBeepFireAndForget() {
    unawaited(playBeep());
  }
}
