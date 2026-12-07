import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// A BroadcastChannel: every tab of this site that opened the same channel
/// name gets the messages, instantly and without any network.
class DisplayChannel {
  DisplayChannel(String name) : _channel = web.BroadcastChannel(name) {
    _channel.onmessage = ((web.MessageEvent event) {
      final JSAny? data = event.data;
      if (data != null && data.isA<JSString>() && !_messages.isClosed) {
        _messages.add((data as JSString).toDart);
      }
    }).toJS;
  }

  static const bool supported = true;

  final web.BroadcastChannel _channel;
  final StreamController<String> _messages =
      StreamController<String>.broadcast();

  Stream<String> get messages => _messages.stream;

  void post(String message) => _channel.postMessage(message.toJS);

  void close() {
    _channel.close();
    _messages.close();
  }
}
