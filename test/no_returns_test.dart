// "No returns accepted": a store setting (Set up your store, Edit store
// details) that makes every receipt say "No returns accepted." instead of
// the return period.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/pdf_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

import 'receipt_black_copies_test.dart' show contentStreams;

const StoreProfile open = StoreProfile(name: 'Corner Shop', returnDays: 30);
final StoreProfile closed = open.copyWith(noReturns: true);

ReceiptData receipt(StoreProfile profile) => ReceiptData.fromSale(
  {
    'receiptNumber': 'R-1',
    'completedAt': DateTime(2026, 12, 9, 14),
    'items': [
      {'name': 'Soap', 'price': 2.0, 'quantity': 1},
    ],
    'subtotal': 2.0,
    'tax': 0.0,
    'grandTotal': 2.0,
    'amountTendered': 2.0,
  },
  profile: profile,
  currencySymbol: '£',
);

void main() {
  group('the setting', () {
    test('off by default, and for stores saved before it existed', () {
      expect(const StoreProfile().noReturns, isFalse);
      final Map<String, dynamic> old = open.toJson()..remove('noReturns');
      expect(StoreProfile.fromJson(old).noReturns, isFalse);
    });

    test('saved and synced with the profile (toJson / fromJson)', () {
      expect(closed.toJson()['noReturns'], isTrue);
      final StoreProfile back = StoreProfile.fromJson(closed.toJson());
      expect(back.noReturns, isTrue);
      expect(back.returnDays, 30, reason: 'the period is kept');
      expect(back.copyWith(noReturns: false).noReturns, isFalse);
      expect(back.copyWith(name: 'X').noReturns, isTrue);
    });

    test('policy text', () {
      expect(ReceiptData.returnPolicyText(closed), 'No returns accepted.');
      expect(
        ReceiptData.returnPolicyText(open),
        'Returns within 30 days with receipt.',
      );
      expect(
        ReceiptData.returnPolicyText(
          const StoreProfile(returnDays: 0, noReturns: true),
        ),
        'No returns accepted.',
      );
    });
  });

  group('receipts', () {
    test('plain text: the no-returns line replaces the period', () {
      final List<String> lines = receipt(closed).plainLines;
      expect(lines, contains('No returns accepted.'));
      expect(lines.join('\n'), isNot(contains('Returns within')));
      expect(
        receipt(open).plainLines,
        contains('Returns within 30 days with receipt.'),
      );
    });

    for (final (String name, Size size) in [
      ('phone', const Size(300, 1400)),
      ('desktop', const Size(900, 1400)),
    ]) {
      testWidgets('preview ($name)', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: ReceiptView(data: receipt(closed)),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('No returns accepted.'), findsOneWidget);
        expect(find.textContaining('Returns within'), findsNothing);
      });
    }

    for (final PaperWidth paper in PaperWidth.values) {
      test('PDF ${paper.name}', () async {
        final Uint8List pdf = await buildPdfReceipt(
          receipt(closed),
          paper: paper,
          target: paper == PaperWidth.mm58
              ? PdfPageFormat(58 * PdfPageFormat.mm, 210 * PdfPageFormat.mm)
              : null,
        );
        final String s = contentStreams(pdf).join('\n');
        for (final String w in ['(No)', '(returns)', '(accepted.)']) {
          expect(s, contains(w));
        }
        expect(s, isNot(contains('(within)')));
      });

      test('web ${paper.name}', () {
        final String html = PrintHtml.receipt(receipt(closed), paper);
        expect(html, contains('No returns accepted.'));
        expect(html, isNot(contains('Returns within')));
      });

      test('Bluetooth / network ${paper.name}', () {
        final String s = String.fromCharCodes(
          buildEscPosReceipt(receipt(closed), paper),
        );
        expect(s, contains('No returns accepted.'));
        expect(s, isNot(contains('Returns within')));
        expect(
          String.fromCharCodes(buildEscPosReceipt(receipt(open), paper)),
          contains('Returns within 30 days'),
        );
      });
    }

    test('A4 PDF', () async {
      final Uint8List pdf = await buildPdfReceipt(
        receipt(closed),
        paper: PaperWidth.mm80,
        target: PdfPageFormat.a4,
      );
      final String s = contentStreams(pdf).join('\n');
      expect(s, contains('(accepted.)'));
      expect(s, isNot(contains('(within)')));
    });
  });

  group('the checkbox', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.instance.init();
    });

    Future<void> pumpForm(
      WidgetTester tester, {
      required bool editing,
      Size size = const Size(800, 2000),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: StoreProfileSetupScreen(isEditing: editing),
        ),
      );
      await tester.pumpAndSettle();
    }

    CheckboxListTile box(WidgetTester tester) =>
        tester.widget<CheckboxListTile>(find.byKey(const Key('no-returns')));
    bool daysEnabled(WidgetTester tester) => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(const Key('return-days')),
            matching: find.byType(TextField),
          ),
        )
        .enabled!;

    testWidgets('Set up your store: unticked, ticks, greys out the days', (
      tester,
    ) async {
      StoreProfileState.notifier.value = const StoreProfile();
      await pumpForm(tester, editing: false);
      expect(find.text('Set up your store'), findsOneWidget);
      expect(find.text('No returns accepted'), findsOneWidget);
      expect(box(tester).value, isFalse);
      expect(daysEnabled(tester), isTrue);

      await tester.ensureVisible(find.byKey(const Key('no-returns')));
      await tester.tap(find.byKey(const Key('no-returns')));
      await tester.pump();
      expect(box(tester).value, isTrue);
      expect(daysEnabled(tester), isFalse);
      expect(
        tester.widget<Text>(find.byKey(const Key('no-returns-help'))).data,
        contains('No returns accepted.'),
      );
    });

    testWidgets('Edit store details: shows the saved value and saves a '
        'change', (tester) async {
      StoreProfileState.notifier.value = open.copyWith(setupComplete: true);
      await pumpForm(tester, editing: true);
      expect(find.text('Edit store details'), findsOneWidget);
      expect(box(tester).value, isFalse);

      await tester.ensureVisible(find.byKey(const Key('no-returns')));
      await tester.tap(find.byKey(const Key('no-returns')));
      await tester.pump();
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(StoreProfileState.current.noReturns, isTrue);
      expect(StoreProfileState.current.returnDays, 30);
      expect(
        StoreProfile.fromJson(StoreProfileState.current.toJson()).noReturns,
        isTrue,
      );
      expect(
        ReceiptData.returnPolicyText(StoreProfileState.current),
        'No returns accepted.',
      );
    });

    testWidgets('Edit store details: a store with it on opens ticked', (
      tester,
    ) async {
      StoreProfileState.notifier.value = closed.copyWith(setupComplete: true);
      await pumpForm(tester, editing: true);
      expect(box(tester).value, isTrue);
      expect(daysEnabled(tester), isFalse);
    });

    for (final bool editing in [false, true]) {
      testWidgets('fits a 320 px phone (${editing ? 'edit' : 'setup'})', (
        tester,
      ) async {
        StoreProfileState.notifier.value = closed.copyWith(
          setupComplete: editing,
        );
        await pumpForm(tester, editing: editing, size: const Size(320, 640));
        await tester.ensureVisible(find.byKey(const Key('no-returns')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('No returns accepted'), findsOneWidget);
      });
    }
  });
}
