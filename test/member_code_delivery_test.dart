import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/member_codes.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class _FailingSender implements MemberCodeSender {
  String? code;

  @override
  Future<CodeDelivery> send(MemberChannel c, String a, String code) async {
    this.code = code;
    return const CodeDelivery.failed('No connection to the store database.');
  }
}

void main() {
  late FakeFirebaseFirestore db;
  late FirestoreCodeSender sender;

  setUp(() {
    StoreProfileState.notifier.value = const StoreProfile(name: 'Sonia Store');
    db = FakeFirebaseFirestore();
    sender = FirestoreCodeSender(firestore: () => db, uid: () => 'store-uid');
  });

  test('email codes go to mail/ in the Trigger Email format', () async {
    final CodeDelivery d = await sender.send(
      MemberChannel.email,
      ' ann@example.com ',
      '123456',
    );
    expect(d.queued, isTrue);
    final docs = (await db.collection('mail').get()).docs;
    expect(docs, hasLength(1));
    final Map<String, dynamic> m = docs.single.data();
    expect(m['to'], 'ann@example.com');
    expect(m['type'], 'membership_code');
    expect(m['uid'], 'store-uid');
    expect(m['createdAt'], isNotNull);
    expect(m['message']['subject'], 'Sonia Store membership code: 123456');
    expect(m['message']['text'], contains('123456'));
    expect(m['message']['html'], contains('<b>123456</b>'));
    expect((await db.collection('sms_messages').get()).docs, isEmpty);
  });

  test('phone codes go to sms_messages/ as {to, body}', () async {
    final CodeDelivery d = await sender.send(
      MemberChannel.phone,
      '+880 1712-345667',
      '654321',
    );
    expect(d.queued, isTrue);
    final Map<String, dynamic> m = (await db.collection('sms_messages').get())
        .docs
        .single
        .data();
    expect(m['to'], '+8801712345667');
    expect(m['body'], contains('654321'));
    expect(m['type'], 'membership_code');
    expect((await db.collection('mail').get()).docs, isEmpty);
  });

  test('delivery reports from the extension are passed on', () async {
    final CodeDelivery d = await sender.send(
      MemberChannel.email,
      'ann@example.com',
      '123456',
    );
    final List<CodeDeliveryState> seen = [];
    final sub = d.updates!.listen((u) => seen.add(u.state));
    final doc = (await db.collection('mail').get()).docs.single.reference;
    await doc.update({
      'delivery': {'state': 'PROCESSING'},
    });
    await doc.update({
      'delivery': {'state': 'SUCCESS'},
    });
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(seen, contains(CodeDeliveryState.queued));
    expect(seen.last, CodeDeliveryState.delivered);
  });

  test('not connected to a store database: a clear failure', () async {
    final CodeDelivery d = await FirestoreCodeSender(
      firestore: () => null,
      uid: () => null,
    ).send(MemberChannel.email, 'a@b.co', '1');
    expect(d.queued, isFalse);
    expect(d.error, contains('not connected'));
  });

  testWidgets('if the code can\'t be sent, staff can show it on screen', (
    tester,
  ) async {
    final _FailingSender failing = _FailingSender();
    MemberCodes.sender = failing;
    addTearDown(() => MemberCodes.sender = FirestoreCodeSender());
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async => result = await verifyMemberCode(context, {
                'name': 'Ann',
                'email': 'ann@example.com',
              }, MemberChannel.email),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('member-code-status'))).data,
      contains('No connection'),
    );
    await tester.tap(find.byKey(const Key('member-code-fallback')));
    await tester.pump();
    expect(find.text('Code: ${failing.code}'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('member-code-field')),
      failing.code!,
    );
    await tester.tap(find.byKey(const Key('member-code-confirm')));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}
