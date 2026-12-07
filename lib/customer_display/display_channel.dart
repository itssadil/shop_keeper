// Messages between browser tabs of the app (same site): a till tab and its
// customer display tabs. Uses the browser's BroadcastChannel on the web;
// other platforms have no tabs, so the stub does nothing.
export 'display_channel_stub.dart'
    if (dart.library.js_interop) 'display_channel_web.dart';
