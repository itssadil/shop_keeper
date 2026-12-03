import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/widgets/delete_account_dialog.dart';

/// Google Play: an in-app way to ask for the account and its data to be
/// deleted (and to withdraw that request).
void main() {
  const String uid = 'owner-1';
  late FakeFirebaseFirestore db;
  final ShopkeeperAccounts accounts = ShopkeeperAccounts.instance;

  Future<Map<String, dynamic>?> accountDoc() async =>
      (await db.collection('users').doc(uid).get()).data();

  setUp(() async {
    db = FakeFirebaseFirestore();
    accounts.debugFirestore = db;
    await db.collection('users').doc(uid).set({
      'email': 'owner@example.com',
      'storeSetupComplete': true,
    });
  });

  tearDown(() => accounts.debugFirestore = null);

  test('a request marks the account; withdrawing clears it', () async {
    expect((await accounts.fetch(uid))!.deletionRequested, isFalse);

    final DateTime at = DateTime(2026, 12, 3, 10);
    await accounts.requestDeletion(uid, email: 'owner@example.com', now: at);
    final ShopkeeperAccount requested = (await accounts.fetch(uid))!;
    expect(requested.deletionRequestedAt, at);
    expect((await accountDoc())!['deletionRequestEmail'], 'owner@example.com');
    // Nothing else on the account changes.
    expect(requested.storeSetupComplete, isTrue);

    await accounts.cancelDeletion(uid);
    expect((await accounts.fetch(uid))!.deletionRequested, isFalse);
    expect(
      (await accountDoc())!.containsKey(
        ShopkeeperAccounts.deletionRequestedKey,
      ),
      isFalse,
    );
  });

  testWidgets('the dialog asks for DELETE, then shows the request and can '
      'withdraw it', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDeleteAccountDialog(
                context,
                uid: uid,
                email: 'owner@example.com',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delete-account-ask')), findsOneWidget);

    ElevatedButton requestButton() => tester.widget<ElevatedButton>(
      find.byKey(const Key('delete-account-request')),
    );
    expect(requestButton().onPressed, isNull, reason: 'not confirmed yet');
    await tester.enterText(
      find.byKey(const Key('delete-account-confirm-text')),
      'delete',
    );
    await tester.pump();
    expect(requestButton().onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('delete-account-request')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delete-account-requested')), findsOneWidget);
    expect((await accounts.fetch(uid))!.deletionRequested, isTrue);

    // Opening it again shows the request, which can be withdrawn.
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delete-account-requested')), findsOneWidget);
    await tester.tap(find.byKey(const Key('delete-account-withdraw')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delete-account-ask')), findsOneWidget);
    expect(find.byKey(const Key('delete-account-withdrawn')), findsOneWidget);
    expect((await accounts.fetch(uid))!.deletionRequested, isFalse);
  });

  testWidgets('cancel leaves the account alone', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: DeleteAccountDialog(uid: uid)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((await accounts.fetch(uid))!.deletionRequested, isFalse);
  });
}
