/// Not on the web: nothing to print this way.
bool get webPrintSupported => false;

Future<bool> printHtmlPage(String html, {String title = 'Print'}) async =>
    false;
