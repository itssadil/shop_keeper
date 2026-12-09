// Prints an HTML page through the browser's print dialog (web only); the
// stub reports it as unsupported everywhere else.
export 'web_print_stub.dart' if (dart.library.js_interop) 'web_print_web.dart';
