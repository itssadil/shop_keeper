import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/customer_display/customer_display_snapshot.dart';
import 'package:shopkeeper/customer_display/display_channel.dart';
import 'package:shopkeeper/customer_display/display_pairing.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/products/drive_images.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Customer display settings of this device, per store.
@immutable
class CustomerDisplaySettings {
  const CustomerDisplaySettings({
    this.pairedTillId = '',
    this.welcomeMessage = '',
    this.shareToOtherDevices = false,
    this.displayId = '',
    this.pairedAt,
  });

  /// The till this device shows when it is used as a customer display.
  final String pairedTillId;

  /// Shown on this till's displays while nothing is being sold.
  final String welcomeMessage;

  /// Also send this till's cart through the store database, so displays on
  /// other devices (signed in to the store) can show it. Browser tabs on the
  /// same computer and this device itself never need it.
  final bool shareToOtherDevices;

  /// This device as a customer display (made once, kept).
  final String displayId;

  /// When the till accepted the pairing code (the till's clock). Null: not
  /// paired with a code (pairings made before codes existed need a new one).
  final DateTime? pairedAt;

  /// Paired with [pairedTillId] by a code the till showed.
  bool get isPaired => pairedTillId.isNotEmpty && pairedAt != null;

  CustomerDisplaySettings copyWith({
    String? pairedTillId,
    String? welcomeMessage,
    bool? shareToOtherDevices,
    String? displayId,
    DateTime? pairedAt,
    bool clearPairedAt = false,
  }) => CustomerDisplaySettings(
    pairedTillId: pairedTillId ?? this.pairedTillId,
    welcomeMessage: welcomeMessage ?? this.welcomeMessage,
    shareToOtherDevices: shareToOtherDevices ?? this.shareToOtherDevices,
    displayId: displayId ?? this.displayId,
    pairedAt: clearPairedAt ? null : (pairedAt ?? this.pairedAt),
  );

  Map<String, dynamic> toJson() => {
    'pairedTillId': pairedTillId,
    'welcomeMessage': welcomeMessage,
    'shareToOtherDevices': shareToOtherDevices,
    'displayId': displayId,
    'pairedAt': pairedAt?.millisecondsSinceEpoch,
  };

  static CustomerDisplaySettings fromJson(dynamic json) {
    if (json is! Map) return const CustomerDisplaySettings();
    return CustomerDisplaySettings(
      pairedTillId: json['pairedTillId']?.toString() ?? '',
      welcomeMessage: json['welcomeMessage']?.toString() ?? '',
      shareToOtherDevices: json['shareToOtherDevices'] == true,
      displayId: json['displayId']?.toString() ?? '',
      pairedAt: json['pairedAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (json['pairedAt'] as num).toInt(),
            )
          : null,
    );
  }
}

/// How a customer display is getting its till's cart.
enum DisplayLinkStatus {
  /// Paired, but nothing heard from the till yet.
  waiting,

  /// Receiving the till's cart.
  live,

  /// The store database can't be reached and no tab of this browser is
  /// sending the cart.
  offline,
}

/// Sends the till's open sale to customer displays.
///
/// Every cart change on the till publishes a [CustomerDisplaySnapshot]:
/// - in the app itself ([latest]), for a Customer View opened on this device;
/// - to other tabs of the same browser (a BroadcastChannel; instant, no
///   network), for a second monitor showing another tab or window;
/// - optionally to the store database (`users/{uid}/liveCarts/{tillId}`),
///   for a tablet or another computer signed in to the same store.
class CustomerDisplay {
  CustomerDisplay._();
  static final CustomerDisplay instance = CustomerDisplay._();

  static const String channelName = 'shopkeeper.customerDisplay.v1';
  static const String cloudCollection = 'liveCarts';

  /// A paid sale stays on the displays this long before "welcome" returns
  /// (unless the next sale starts sooner).
  static const Duration thankYouTime = Duration(seconds: 12);

  /// Tabs repeat the latest cart this often, so displays know the till is
  /// still there.
  static const Duration heartbeat = Duration(seconds: 4);

  /// This run of the app on this device.
  final String publisherId = _token(12);
  int _seq = 0;

  /// The last snapshot this device published.
  final ValueNotifier<CustomerDisplaySnapshot?> latest = ValueNotifier(null);

  /// Bumped when this device's display settings change.
  final ValueNotifier<int> settingsChanged = ValueNotifier(0);

  DisplayChannel? _channel;
  StreamSubscription<String>? _channelSub;
  Timer? _heartbeatTimer;
  Timer? _cloudTimer;

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  bool get _inDemo => AppData.instance.namespace == AppData.demoNamespace;
  CustomerDisplaySettings _demoSettings = const CustomerDisplaySettings();

  String get _settingsKey => 'customerDisplay.${AppData.instance.namespace}.v1';

  CustomerDisplaySettings get settings {
    if (_inDemo || !LocalStore.instance.isReady) return _demoSettings;
    return CustomerDisplaySettings.fromJson(
      LocalStore.instance.readJson(_settingsKey),
    );
  }

  Future<void> saveSettings(
    CustomerDisplaySettings value, {
    bool republish = true,
  }) async {
    if (_inDemo || !LocalStore.instance.isReady) {
      _demoSettings = value;
    } else {
      await LocalStore.instance.writeJson(_settingsKey, value.toJson());
    }
    settingsChanged.value++;
    // The welcome message and sharing apply to this till's next update.
    // A device that is only a display must not send its own (empty) cart.
    if (republish && _actingAsTill) _publish(force: true);
  }

  /// Saves this device as a display of [tillId], paired at [pairedAt] (the
  /// till's clock). Only called once the till accepted the code.
  Future<void> savePairing(String tillId, DateTime pairedAt) => saveSettings(
    settings.copyWith(pairedTillId: tillId.trim(), pairedAt: pairedAt),
    // This screen's role as a display: never a reason to send a cart.
    republish: false,
  );

  /// Forgets this device's pairing (after the unpair code, or when the
  /// till removed this display).
  Future<void> unpair() => saveSettings(
    settings.copyWith(pairedTillId: '', clearPairedAt: true),
    republish: false,
  );

  /// This device's id as a customer display, made on first use.
  String get displayId {
    final String saved = settings.displayId;
    if (saved.isNotEmpty) return _displayId = saved;
    // Made once; kept in memory until the saved copy is there.
    final String id = _displayId ??= _token(10);
    unawaited(saveSettings(settings.copyWith(displayId: id)));
    return id;
  }

  String? _displayId;

  /// Where the app should open after start-up instead of the Sell screen:
  /// the Customer View, when this device is paired as a customer display
  /// (a restart, a reload, or the site's address opened again). A browser
  /// tab that is being used as a till stays a till.
  String? displayStartRoute() {
    final CustomerDisplaySettings s = settings;
    if (!s.isPaired || tillById(s.pairedTillId) == null) return null;
    if (readTabRole() == tabRoleTill) return null;
    return '${AppRoutes.customerView}?tillId='
        '${Uri.encodeQueryComponent(s.pairedTillId)}';
  }

  static const String tabRoleTill = 'till';
  static const String tabRoleDisplay = 'display';

  /// Remembers what this tab (this run, off the web) is used as.
  void markTabAs(String role) => writeTabRole(role);

  /// The store's till with [id], or null.
  static Till? tillById(String id) {
    final String clean = id.trim();
    if (clean.isEmpty) return null;
    for (final Till t in TillService.instance.tills) {
      if (t.id == clean) return t;
    }
    return null;
  }

  /// The store database can carry the cart (a signed-in store, not the demo).
  bool get cloudAvailable => !_inDemo && _firestore != null && _uid != null;

  /// Test hooks: an in-memory store database and its signed-in user id.
  @visibleForTesting
  FirebaseFirestore? debugFirestore;
  @visibleForTesting
  String? debugUid;

  FirebaseFirestore? get _firestore =>
      debugFirestore ?? FirebaseService.instance.firestore;
  String? get _uid =>
      debugUid ?? FirebaseService.instance.auth?.currentUser?.uid;

  DocumentReference<Map<String, dynamic>>? cloudDoc(String tillId) {
    final FirebaseFirestore? db = _firestore;
    final String? uid = _uid;
    if (_inDemo || db == null || uid == null || tillId.isEmpty) return null;
    return db
        .collection('users')
        .doc(uid)
        .collection(cloudCollection)
        .doc(tillId);
  }

  // ---------------------------------------------------------------------------
  // Publishing (the till)
  // ---------------------------------------------------------------------------

  /// This device has rung up sales this run (its Sell screen publishes), so
  /// it is a till. A device or tab only used as a display never publishes.
  bool _actingAsTill = false;

  /// Publishes this till's open sale. Called by the Sell screen after every
  /// cart change.
  void publishCart({bool force = false}) {
    _actingAsTill = true;
    _publish(force: force);
  }

  void _publish({bool force = false}) {
    // Showing a customer display: this app run is not a till now.
    if (DisplayPairing.instance.showingAsDisplay) return;
    // Listen for display tabs that open later and ask for the cart.
    openChannel();
    final Till? till = TillService.instance.activeTill;
    if (till == null) return;
    final CustomerDisplaySnapshot? last = latest.value;
    final bool cartEmpty = !Cart.cart.any(
      (i) => i is Map && i['isSelected'] != false,
    );
    // Keep "thank you" on screen after a sale until the next one starts.
    if (cartEmpty &&
        last != null &&
        last.tillId == till.id &&
        last.phase == CustomerDisplayPhase.completed &&
        DateTime.now().difference(last.at) < thankYouTime) {
      return;
    }
    final CustomerDisplaySnapshot next = _decorate(
      CustomerDisplaySnapshot.fromCart(
        Cart.cart,
        tillId: till.id,
        tillName: till.name,
        storeName: StoreProfileState.current.name,
        currencySymbol: Currencies.selectedSymbol,
        taxRate: Amounts.defaultTax,
        taxIncluded: Amounts.taxIncluded,
        publisherId: publisherId,
        seq: ++_seq,
        welcomeMessage: settings.welcomeMessage,
      ),
    );
    if (!force && last != null && _sameContent(last, next)) return;
    _emit(next);
  }

  /// Shows [sale] (just paid on this till) as completed on the displays.
  /// Call before the cart is cleared, so members-only line discounts are
  /// still recognised.
  void publishSale(Map sale) {
    if (DisplayPairing.instance.showingAsDisplay) return;
    final Till? till = TillService.instance.activeTill;
    if (till == null) return;
    _emit(
      _decorate(
        CustomerDisplaySnapshot.fromSale(
          sale,
          tillId: till.id,
          tillName: till.name,
          storeName: StoreProfileState.current.name,
          currencySymbol: Currencies.selectedSymbol,
          publisherId: publisherId,
          seq: ++_seq,
          welcomeMessage: settings.welcomeMessage,
        ),
      ),
    );
  }

  /// The payment method chosen at checkout for the open sale, and the
  /// checkout panel that chose it.
  String _payMethod = '';
  Object? _payOwner;
  String get payMethod => _payMethod;

  /// The cashier chose [method] for the open sale ([owner]: the checkout
  /// panel). Its payment QR code, if it has one, shows on the displays.
  void selectPayment(String method, {Object? owner}) {
    _payOwner = owner;
    if (method == _payMethod) return;
    _payMethod = method;
    if (_actingAsTill) _publish();
  }

  /// [owner]'s checkout panel closed: no method chosen any more (unless a
  /// newer panel already chose one).
  void clearPayment(Object owner) {
    if (!identical(owner, _payOwner)) return;
    _payOwner = null;
    selectPayment('');
  }

  /// Adds the till's paired displays, the store logo (none in the demo) and
  /// the chosen method's payment QR code (only while a sale is open).
  CustomerDisplaySnapshot _decorate(CustomerDisplaySnapshot s) {
    final PaymentMethod? method = PaymentMethods.byName(_payMethod);
    final bool qr =
        s.phase == CustomerDisplayPhase.active && (method?.hasQr ?? false);
    return s.withExtras(
      displays: DisplayPairing.instance.displaysOf(s.tillId),
      displaysAt: DisplayPairing.instance.displaysAt,
      logoUrl: _inDemo ? '' : StoreProfileState.current.logoUrl,
      storeDescription: StoreProfileState.current.address.trim(),
      payMethod: qr ? method!.name : '',
      payQr: qr && !method!.hasQrImage ? method.qr.trim() : '',
      payQrImage: qr && method!.hasQrImage
          ? DriveImages.thumbnailUrl(
              method.qrImageId,
              width: 800,
              version: method.qrImageVersion,
            )
          : '',
    );
  }

  /// This device rang up a sale this run (its Sell screen publishes).
  bool get actingAsTill => _actingAsTill;

  /// Sends this till's current state again (e.g. after a display was paired
  /// or removed), when this device is a till.
  void republish() {
    if (_actingAsTill) _publish(force: true);
  }

  static bool _sameContent(
    CustomerDisplaySnapshot a,
    CustomerDisplaySnapshot b,
  ) {
    final Map<String, dynamic> ja = a.toJson()
      ..remove('seq')
      ..remove('at');
    final Map<String, dynamic> jb = b.toJson()
      ..remove('seq')
      ..remove('at');
    return jsonEncode(ja) == jsonEncode(jb);
  }

  void _emit(CustomerDisplaySnapshot snapshot) {
    latest.value = snapshot;
    _postToTabs(snapshot);
    _heartbeatTimer ??= DisplayChannel.supported
        ? Timer.periodic(heartbeat, (_) {
            final CustomerDisplaySnapshot? s = latest.value;
            if (s != null) _postToTabs(s);
          })
        : null;
    // Through the store database when switched on, or when this till has
    // paired displays (they may be on other devices).
    final bool share =
        settings.shareToOtherDevices ||
        DisplayPairing.instance.displaysOf(snapshot.tillId).isNotEmpty;
    if (share && cloudAvailable) {
      _cloudTimer?.cancel();
      // Quick changes (scanning several items) become one write.
      _cloudTimer = Timer(const Duration(milliseconds: 350), _writeCloud);
    }
  }

  Future<void> _writeCloud() async {
    final CustomerDisplaySnapshot? s = latest.value;
    if (s == null) return;
    final DocumentReference<Map<String, dynamic>>? doc = cloudDoc(s.tillId);
    if (doc == null) return;
    try {
      await doc.set({
        'snapshot': s.toJson(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('CustomerDisplay: could not share the cart: $e');
    }
  }

  /// This device's browser channel (opened on first use; null off the web).
  DisplayChannel? openChannel() {
    if (!DisplayChannel.supported) return null;
    final DisplayChannel? existing = _channel;
    if (existing != null) return existing;
    final DisplayChannel created = DisplayChannel(channelName);
    _channel = created;
    // A display tab that just opened asks for the current cart.
    _channelSub = created.messages.listen((raw) {
      final dynamic msg = _decode(raw);
      if (msg is! Map || msg['type'] != 'hello') return;
      // Nothing sent yet (an empty cart since the app started): send the
      // current state now, so the display shows "Live" straight away.
      if (_actingAsTill && latest.value == null) _publish(force: true);
      final CustomerDisplaySnapshot? s = latest.value;
      if (s != null && s.tillId == msg['tillId']) _postToTabs(s);
    });
    return created;
  }

  void _postToTabs(CustomerDisplaySnapshot s) => openChannel()?.post(
    jsonEncode({'type': 'snapshot', 'snapshot': s.toJson()}),
  );

  static dynamic _decode(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  void debugReset() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _cloudTimer?.cancel();
    _channelSub?.cancel();
    _channel?.close();
    _channel = null;
    latest.value = null;
    _actingAsTill = false;
    _demoSettings = const CustomerDisplaySettings();
    DisplayPairing.instance.debugReset();
    _displayId = null;
    writeTabRole('');
  }

  static String token(int length) => _token(length);

  static dynamic decode(String raw) => _decode(raw);

  static String _token(int length) {
    final Random rng = Random.secure();
    const String chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(
      length,
      (_) => chars[rng.nextInt(chars.length)],
    ).join();
  }
}

/// A customer display's live view of one till: the newest snapshot from any
/// route (this device, another browser tab, the store database) and how the
/// link is doing.
class CustomerDisplayFeed {
  CustomerDisplayFeed(this.tillId, {this.includeThisDevice = true});

  /// Also take this app run's own cart ("Show on this device"). Off for a
  /// screen paired as a customer display: its own run is not the till.
  final bool includeThisDevice;

  final String tillId;

  final ValueNotifier<CustomerDisplaySnapshot?> snapshot = ValueNotifier(null);
  final ValueNotifier<DisplayLinkStatus> status = ValueNotifier(
    DisplayLinkStatus.waiting,
  );

  /// Where the cart last came from ("this device", "browser tab", "store
  /// database"), for the status line.
  final ValueNotifier<String> source = ValueNotifier('');

  StreamSubscription<String>? _tabSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _cloudSub;
  Timer? _statusTimer;
  DateTime? _lastTabMessage;
  bool _cloudLive = false;
  bool _cloudHasCart = false;
  bool _cloudFailed = false;
  bool _started = false;

  CustomerDisplay get _hub => CustomerDisplay.instance;

  void start() {
    if (_started) return;
    _started = true;

    // This device is the till.
    if (includeThisDevice) {
      _hub.latest.addListener(_onLocal);
      _onLocal();
    }

    // Another tab of this browser is the till.
    final DisplayChannel? ch = _hub.openChannel();
    if (ch != null) {
      _tabSub = ch.messages.listen(_onTabMessage);
      ch.post(jsonEncode({'type': 'hello', 'tillId': tillId}));
    }

    // Another device, through the store database.
    final DocumentReference<Map<String, dynamic>>? doc = _hub.cloudDoc(tillId);
    if (doc != null) {
      _cloudSub = doc
          .snapshots(includeMetadataChanges: true)
          .listen(
            (d) {
              _cloudFailed = false;
              _cloudLive = !d.metadata.isFromCache;
              final CustomerDisplaySnapshot? s =
                  CustomerDisplaySnapshot.fromJson(d.data()?['snapshot']);
              _cloudHasCart = s != null;
              if (s != null) _accept(s, 'store database');
              _updateStatus();
            },
            onError: (Object e) {
              debugPrint('CustomerDisplayFeed: $e');
              _cloudFailed = true;
              _cloudLive = false;
              _updateStatus();
            },
          );
    }

    _statusTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _updateStatus(),
    );
    _updateStatus();
  }

  void _onLocal() {
    final CustomerDisplaySnapshot? s = _hub.latest.value;
    if (s != null) _accept(s, 'this device');
    _updateStatus();
  }

  void _onTabMessage(String raw) {
    final dynamic msg = CustomerDisplay._decode(raw);
    if (msg is! Map || msg['type'] != 'snapshot') return;
    final CustomerDisplaySnapshot? s = CustomerDisplaySnapshot.fromJson(
      msg['snapshot'],
    );
    if (s == null || s.tillId != tillId) return;
    _lastTabMessage = DateTime.now();
    _accept(s, 'browser tab');
    _updateStatus();
  }

  /// Keeps the newest snapshot of this till; late or repeated ones from any
  /// route are ignored, so quick changes never show an older cart.
  void _accept(CustomerDisplaySnapshot s, String from) {
    if (s.tillId != tillId) return;
    final CustomerDisplaySnapshot? current = snapshot.value;
    if (current != null && !current.isOlderThan(s)) return;
    snapshot.value = s;
    source.value = from;
  }

  void _updateStatus() {
    final bool local = includeThisDevice && _hub.latest.value?.tillId == tillId;
    final DateTime? tab = _lastTabMessage;
    final bool tabLive =
        tab != null &&
        DateTime.now().difference(tab) < CustomerDisplay.heartbeat * 3;
    if (local || tabLive || (_cloudLive && _cloudHasCart)) {
      status.value = DisplayLinkStatus.live;
    } else if (_cloudFailed || (_cloudHasCart && !_cloudLive)) {
      status.value = DisplayLinkStatus.offline;
    } else {
      status.value = DisplayLinkStatus.waiting;
    }
  }

  void dispose() {
    _hub.latest.removeListener(_onLocal);
    _tabSub?.cancel();
    _cloudSub?.cancel();
    _statusTimer?.cancel();
    snapshot.dispose();
    status.dispose();
    source.dispose();
  }
}
