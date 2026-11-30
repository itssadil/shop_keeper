import 'dart:typed_data';

const bool networkPrintingSupported = false;

Future<void> sendToNetworkPrinter(
  String host,
  int port,
  Uint8List bytes, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  throw UnsupportedError(
    'Network printers can\'t be reached from a web browser. '
    'Use the system printer or the Android app.',
  );
}
