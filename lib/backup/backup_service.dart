import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/data_schema.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// Writes one exported file and returns where it went.
typedef BackupWriter = Future<String> Function(String fileName, String content);

/// The result of an export.
class BackupResult {
  const BackupResult({required this.paths, required this.at});
  final List<String> paths;
  final DateTime at;

  String get folder => paths.isEmpty ? '' : p.dirname(paths.first);
}

/// Local backups: one JSON file with everything (versioned with
/// [DataSchema]) and CSV files to open in a spreadsheet. The time of the
/// last export is remembered per store, with a reminder when it is old.
class BackupService {
  BackupService._();

  /// Marks a ShopKeeper backup file.
  static const String kind = 'shopkeeper-backup';

  /// After this long without an export, the Profile screen reminds.
  static const Duration reminderAfter = Duration(days: 7);

  /// Where files go (replaced in tests).
  static BackupWriter writer = _writeToDisk;

  /// Shown under Profile while an export runs or finishes.
  static final ValueNotifier<DateTime?> lastBackup = ValueNotifier(null);

  static String get _ns => AppData.instance.namespace;

  static DateTime? get lastBackupAt => LocalStore.instance.isReady
      ? LocalStore.instance.lastBackupAt(_ns)
      : null;

  /// Refreshes [lastBackup] for the store loaded now.
  static void refresh() => lastBackup.value = lastBackupAt;

  /// True when there was no export yet, or the last one is older than
  /// [reminderAfter].
  static bool needsReminder(DateTime? last, {DateTime? now}) =>
      last == null || (now ?? DateTime.now()).difference(last) > reminderAfter;

  // ---------------------------------------------------------------------------
  // Content
  // ---------------------------------------------------------------------------

  static Object? _enc(dynamic v) => v is DateTime ? v.toIso8601String() : '$v';

  /// The whole store as one JSON document.
  static Map<String, dynamic> buildJson({DateTime? now}) {
    final Map<String, dynamic> profile = Map<String, dynamic>.from(
      StoreProfileState.current.toJson(),
    );
    // Till PINs never leave the device in a backup file.
    final dynamic tills = profile['tills'];
    if (tills is List) {
      profile['tills'] = [
        for (final dynamic t in tills)
          if (t is Map) {'id': t['id'], 'name': t['name']},
      ];
    }
    return {
      'kind': kind,
      DataSchema.key: DataSchema.current,
      'exportedAt': (now ?? DateTime.now()).toIso8601String(),
      'store': profile,
      'data': AppData.instance.snapshot(),
    };
  }

  static String encodeJson(Map<String, dynamic> backup) =>
      const JsonEncoder.withIndent('  ', _enc).convert(backup);

  /// Reads a backup file, upgrading older versions. Throws [FormatException]
  /// for files that aren't backups and [SchemaTooNewException] for backups
  /// from a newer app.
  static Map<String, dynamic> readJson(String source) {
    final dynamic decoded = jsonDecode(source);
    if (decoded is! Map || decoded['kind'] != kind) {
      throw const FormatException('Not a ShopKeeper backup file.');
    }
    final Map<String, dynamic> out = DataSchema.migrate(decoded);
    final dynamic data = out['data'];
    if (data is Map) {
      out['data'] = DataSchema.migrate({
        ...data,
        DataSchema.key: data[DataSchema.key] ?? decoded[DataSchema.key],
      });
    }
    return out;
  }

  /// One CSV cell: quoted when needed; text that a spreadsheet would run
  /// as a formula is prefixed with ' so it stays text.
  static String _cell(Object? v) {
    if (v == null) return '';
    if (v is num) return v is double ? v.toStringAsFixed(2) : '$v';
    String s = v is DateTime ? v.toIso8601String() : v.toString();
    if (s.isNotEmpty && '=+-@\t\r'.contains(s[0])) s = "'$s";
    if (s.contains(RegExp(r'[",\n\r]'))) s = '"${s.replaceAll('"', '""')}"';
    return s;
  }

  static String toCsv(List<List<Object?>> rows) =>
      '${rows.map((r) => r.map(_cell).join(',')).join('\r\n')}\r\n';

  static String productsCsv([List? products]) => toCsv([
    [
      'Name',
      'Barcode',
      'Selling price',
      'Cost price',
      'Stock',
      'Discount type',
      'Discount value',
      'Members only',
      'Added on till',
      'Last changed on till',
    ],
    for (final dynamic x in products ?? Products.products)
      if (x is Map && x['type'] != 'discount')
        [
          x['name'],
          x['barcode'],
          ProductPricingHelper.toDouble(x['price']),
          ProductPricingHelper.toDouble(x['ogPrice']),
          ProductPricingHelper.toInt(x['stock']),
          x['discountType'],
          ProductPricingHelper.toDouble(x['discountValue']),
          x['membersOnly'] == true ? 'yes' : 'no',
          x['addedOnTill'],
          x['updatedOnTill'],
        ],
  ]);

  static String membersCsv([List? members]) => toCsv([
    ['Name', 'Card', 'Phone', 'Email', 'Tier', 'Tier expires', 'Joined'],
    for (final dynamic m in members ?? Members.members)
      if (m is Map)
        [
          m['name'],
          m['barcode'],
          m['phone'],
          m['email'],
          m['tier'],
          m['expiresAt'],
          m['joinedAt'],
        ],
  ]);

  static String salesCsv([List? sales]) => toCsv([
    [
      'Receipt',
      'Date',
      'Status',
      'Payment',
      'Subtotal',
      'Discounts',
      'Tax',
      'Tax included',
      'Total',
      'Refunded',
      'Till',
      'Member',
      'Reason',
    ],
    for (final dynamic s in sales ?? History.historyNotifier.value)
      if (s is Map)
        [
          s['receiptNumber'],
          s['completedAt'] ?? s['date'],
          s['status'] ?? 'Completed',
          s['paymentMethod'],
          ProductPricingHelper.toDouble(s['subtotal']),
          ProductPricingHelper.toDouble(s['discounts']),
          ProductPricingHelper.toDouble(s['tax']),
          ProductPricingHelper.taxIncludedOf(s) ? 'yes' : 'no',
          ProductPricingHelper.toDouble(s['grandTotal']),
          ProductPricingHelper.toDouble(s['refundAmount']),
          s['tillName'] ?? s['deviceName'],
          s['memberName'],
          s['lastAdjustReason'],
        ],
  ]);

  static String cashbookCsv([List<CashEntry>? entries]) => toCsv([
    ['Date', 'Type', 'Amount', 'Drawer effect', 'Category', 'Note', 'Till'],
    for (final CashEntry e in entries ?? CashBook.instance.entries.value)
      [
        e.at,
        e.type.name,
        e.amount,
        e.drawerEffect,
        e.category,
        e.note,
        e.deviceName,
      ],
  ]);

  // ---------------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------------

  static String _stamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}';
  }

  static Future<BackupResult> _finish(List<String> paths, DateTime at) async {
    // The demo keeps nothing on the device, not even this time.
    if (LocalStore.instance.isReady && _ns != AppData.demoNamespace) {
      await LocalStore.instance.setLastBackupAt(_ns, at);
    }
    lastBackup.value = at;
    return BackupResult(paths: paths, at: at);
  }

  /// Exports everything as one JSON file.
  static Future<BackupResult> exportJson({DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final String path = await writer(
      'shopkeeper-backup-${_stamp(at)}.json',
      encodeJson(buildJson(now: at)),
    );
    return _finish([path], at);
  }

  /// Exports products, members, sales and the cash book as CSV files.
  static Future<BackupResult> exportCsv({DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    final String s = _stamp(at);
    final List<String> paths = [
      await writer('products-$s.csv', productsCsv()),
      await writer('members-$s.csv', membersCsv()),
      await writer('sales-$s.csv', salesCsv()),
      await writer('cashbook-$s.csv', cashbookCsv()),
    ];
    return _finish(paths, at);
  }

  /// The folder exports go to (created when missing).
  static Future<Directory> backupFolder() async {
    if (kIsWeb) {
      throw UnsupportedError('Exporting files is not available on the web.');
    }
    Directory? base;
    try {
      if (Platform.isAndroid) {
        base = await getExternalStorageDirectory();
      } else if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        base = await getDownloadsDirectory();
      }
    } catch (_) {
      base = null;
    }
    base ??= await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(base.path, 'ShopKeeper Backups'));
    await dir.create(recursive: true);
    return dir;
  }

  static Future<String> _writeToDisk(String fileName, String content) async {
    final Directory dir = await backupFolder();
    final File file = File(p.join(dir.path, fileName));
    // Write then rename, so a crash never leaves a half-written file.
    final File tmp = File('${file.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    if (await file.exists()) await file.delete();
    await tmp.rename(file.path);
    return file.path;
  }
}
