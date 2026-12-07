/// No browser tabs on this platform: nothing is sent or received.
class DisplayChannel {
  DisplayChannel(String name);

  static const bool supported = false;

  Stream<String> get messages => const Stream<String>.empty();

  void post(String message) {}

  void close() {}
}
