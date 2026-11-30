import 'dart:io';
import 'dart:typed_data';

const bool networkPrintingSupported = true;

/// Opens a TCP connection to the printer (raw/JetDirect, usually port 9100),
/// writes the receipt and closes the connection.
Future<void> sendToNetworkPrinter(
  String host,
  int port,
  Uint8List bytes, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  final Socket socket = await Socket.connect(host, port, timeout: timeout);
  try {
    socket.add(bytes);
    await socket.flush().timeout(timeout);
  } finally {
    await socket.close();
    socket.destroy();
  }
}
