import 'package:flutter/foundation.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till.dart';

/// A till action that couldn't be done, with a message for the screen.
class TillException implements Exception {
  const TillException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The store's tills (synced with the store profile, so every device sees
/// the same list) and the till this device is working as.
///
/// A store always has at least one till. Each device activates one; a till
/// with a PIN asks for it when a device starts using it.
class TillService {
  TillService._() {
    StoreProfileState.notifier.addListener(_onProfileChanged);
  }
  static final TillService instance = TillService._();

  List<Till> get tills => StoreProfileState.current.tills;

  String get _ns => AppData.instance.namespace;

  /// The demo saves nothing, not even this device's till choice.
  bool get _inDemo => _ns == AppData.demoNamespace;
  String _demoActive = '';

  String get _activeId =>
      _inDemo ? _demoActive : LocalStore.instance.activeTillId(_ns);

  /// The till this device works as, or null when none is chosen yet.
  Till? get activeTill {
    final String id = _activeId;
    for (final Till t in tills) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// This device must pick a till before selling.
  bool get needsChoice => tills.isNotEmpty && activeTill == null;

  /// Makes sure the store has at least one till, and that this device uses
  /// one when that needs no PIN. Older stores get their first till here
  /// (named after the device's old till name).
  Future<void> ensureReady() async {
    if (!AppData.instance.isAccountLoaded) return;
    if (tills.isEmpty) {
      final String name = LocalStore.instance.deviceName.isEmpty
          ? 'Till 1'
          : LocalStore.instance.deviceName;
      final Till first = Till.create(name);
      await _save([first]);
      await _setActive(first);
      return;
    }
    if (activeTill == null && tills.length == 1 && !tills.single.requiresPin) {
      await _setActive(tills.single);
    }
  }

  /// The till a new store starts with.
  static Till firstTill() => Till.create(
    LocalStore.instance.deviceName.isEmpty
        ? 'Till 1'
        : LocalStore.instance.deviceName,
  );

  /// Adds a till. [pin] null = no PIN required.
  Future<Till> add(String name, {String? pin}) async {
    final String clean = name.trim();
    _checkName(clean);
    if (pin != null) _checkPin(pin);
    final Till till = Till.create(clean, pin: pin);
    await _save([...tills, till]);
    return till;
  }

  Future<void> rename(Till till, String name) async {
    final String clean = name.trim();
    _checkName(clean, except: till.id);
    await _replace(till.renamed(clean));
  }

  /// Sets a new PIN, or removes it when [pin] is null.
  Future<void> changePin(Till till, String? pin) async {
    if (pin != null) _checkPin(pin);
    await _replace(till.withPin(pin));
  }

  /// Removes a till; the last one can't be removed.
  Future<void> remove(Till till) async {
    if (tills.length <= 1) {
      throw const TillException('A store needs at least one till.');
    }
    final bool wasActive = activeTill?.id == till.id;
    await _save([
      for (final Till t in tills)
        if (t.id != till.id) t,
    ]);
    if (wasActive) {
      if (_inDemo) {
        _demoActive = '';
      } else {
        await LocalStore.instance.setActiveTillId(_ns, '');
      }
      activeTillChanged.value++;
    }
  }

  /// Starts using [till] on this device. Throws [TillException] when its PIN
  /// is wrong.
  Future<void> activate(Till till, {String pin = ''}) async {
    if (!till.checkPin(pin)) throw const TillException('Wrong PIN.');
    await _setActive(till);
  }

  void _checkName(String name, {String? except}) {
    if (name.isEmpty) throw const TillException('Enter a till name.');
    final bool taken = tills.any(
      (t) => t.id != except && t.name.toLowerCase() == name.toLowerCase(),
    );
    if (taken) throw TillException('There is already a till called "$name".');
  }

  void _checkPin(String pin) {
    final String? problem = Till.validatePin(pin);
    if (problem != null) throw TillException(problem);
  }

  Future<void> _replace(Till updated) => _save([
    for (final Till t in tills) t.id == updated.id ? updated : t,
  ]);

  Future<void> _save(List<Till> list) => AppData.instance.saveStoreProfile(
    StoreProfileState.current.copyWith(tills: list),
  );

  Future<void> _setActive(Till till) async {
    if (_inDemo) {
      _demoActive = till.id;
    } else {
      await LocalStore.instance.setActiveTillId(_ns, till.id);
      // Receipts, sales and the cash book show the till by this name.
      await LocalStore.instance.setDeviceName(till.name);
    }
    activeTillChanged.value++;
  }

  /// The name sales and reports record for this device's till.
  String get activeTillName =>
      activeTill?.name ?? (_inDemo ? '' : LocalStore.instance.deviceName);

  /// Bumped when this device's till changes (for screens showing it).
  final ValueNotifier<int> activeTillChanged = ValueNotifier(0);

  /// Keeps the device's till name current when the till is renamed on
  /// another device.
  void _onProfileChanged() {
    if (!LocalStore.instance.isReady ||
        !AppData.instance.isAccountLoaded ||
        _inDemo) {
      return;
    }
    final Till? till = activeTill;
    if (till != null && till.name != LocalStore.instance.deviceName) {
      LocalStore.instance.setDeviceName(till.name);
      activeTillChanged.value++;
    }
  }
}
