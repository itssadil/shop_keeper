// Sends raw bytes to a network printer. Uses dart:io sockets where they
// exist; on the web (no raw sockets) the stub reports it as unsupported.
export 'network_printer_stub.dart'
    if (dart.library.io) 'network_printer_io.dart';
