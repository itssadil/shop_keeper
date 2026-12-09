import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

bool get webPrintSupported => true;

const String _frameId = 'shopkeeper-print-frame';

/// Opens the browser's print dialog for [html].
///
/// The page goes into a tiny but real iframe (1 × 1 px, transparent).
/// Hidden or zero-sized frames, as the PDF route used, are often not laid
/// out or painted, which left Chrome's print preview blank. Printing waits
/// until the page, its fonts and its images (barcodes, cards) are ready.
Future<bool> printHtmlPage(String html, {String title = 'Print'}) async {
  web.document.getElementById(_frameId)?.remove();
  final web.HTMLIFrameElement frame =
      web.document.createElement('iframe') as web.HTMLIFrameElement;
  frame.id = _frameId;
  frame.title = title;
  frame.setAttribute(
    'style',
    'position: fixed; right: 0; bottom: 0; width: 1px; height: 1px; '
        'border: 0; opacity: 0; pointer-events: none; z-index: -1;',
  );
  final Completer<void> loaded = Completer<void>();
  frame.addEventListener(
    'load',
    ((web.Event _) {
      if (!loaded.isCompleted) loaded.complete();
    }).toJS,
  );
  frame.srcdoc = html.toJS;
  web.document.body!.append(frame);

  try {
    await loaded.future.timeout(const Duration(seconds: 10));
    final web.Window? win = frame.contentWindow;
    final web.Document? doc = frame.contentDocument;
    if (win == null || doc == null) return false;
    // Fonts and images first, so the preview shows everything.
    try {
      await doc.fonts.ready.toDart.timeout(const Duration(seconds: 3));
    } catch (_) {}
    final web.HTMLCollection imgs = doc.getElementsByTagName('img');
    for (int i = 0; i < imgs.length; i++) {
      final web.HTMLImageElement img = imgs.item(i)! as web.HTMLImageElement;
      try {
        await img.decode().toDart.timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    // One more frame so layout is done before the dialog snapshots it.
    final Completer<void> painted = Completer<void>();
    win.requestAnimationFrame(
      ((num _) {
        if (!painted.isCompleted) painted.complete();
      }).toJS,
    );
    await painted.future.timeout(
      const Duration(milliseconds: 500),
      onTimeout: () {},
    );
    win.focus();
    win.print();
    return true;
  } catch (_) {
    return false;
  } finally {
    // print() returns when the dialog closes (Chrome, Firefox); Safari
    // returns at once, so the frame stays a while for it.
    Timer(const Duration(seconds: 60), () => frame.remove());
  }
}
