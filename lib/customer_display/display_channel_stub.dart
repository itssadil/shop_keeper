/// No browser tabs on this platform: nothing is sent or received.
class DisplayChannel {
  DisplayChannel(String name);

  static const bool supported = false;

  Stream<String> get messages => const Stream<String>.empty();

  void post(String message) {}

  void close() {}
}

String? _tabRole;

/// What this run of the app is being used as ('till' or 'display'). Off the
/// web the app is one "tab" that restarts empty.
String? readTabRole() => _tabRole;

void writeTabRole(String role) => _tabRole = role;
