import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/member_codes.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class _FailingSender implements MemberCodeSender {
  String? code;

  @override
  Future<CodeDelivery> send(String phone, String code) async {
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

  test('codes are texted: sms_messages/ as {to, body}', () async {
    final CodeDelivery d = await sender.send('+880 1712-345667', '654321');
    expect(d.queued, isTrue);
    final Map<String, dynamic> m = (await db.collection('sms_messages').get())
        .docs
        .single
        .data();
    expect(m['to'], '+8801712345667');
    expect(m['body'], contains('Sonia Store membership code: 654321'));
    expect(m['type'], 'membership_code');
    expect(m['uid'], 'store-uid');
    expect(m['createdAt'], isNotNull);
    expect(m.containsKey('message'), isFalse);
  });

  test('nothing is ever queued for email', () async {
    await sender.send('+447700900123', '111111');
    expect((await db.collection('mail').get()).docs, isEmpty);
  });

  test('no phone number: a clear failure, nothing queued', () async {
    final CodeDelivery d = await sender.send('  ', '111111');
    expect(d.queued, isFalse);
    expect(d.error, contains('no phone number'));
    expect((await db.collection('sms_messages').get()).docs, isEmpty);
  });

  test('delivery reports from the SMS extension are passed on', () async {
    final CodeDelivery d = await sender.send('+447700900123', '123456');
    final List<CodeDeliveryState> seen = [];
    final sub = d.updates!.listen((u) => seen.add(u.state));
    final doc =
        (await db.collection('sms_messages').get()).docs.single.reference;
    await doc.update({
      'delivery': {'state': 'PROCESSING'},
    });
    await doc.update({
      'delivery': {'state': 'ERROR', 'errorMessage': 'Invalid number'},
    });
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(seen, contains(CodeDeliveryState.queued));
    expect(seen.last, CodeDeliveryState.failed);
  });

  test('not connected to a store database: a clear failure', () async {
    final CodeDelivery d = await FirestoreCodeSender(
      firestore: () => null,
      uid: () => null,
    ).send('+447700900123', '1');
    expect(d.queued, isFalse);
    expect(d.error, contains('not connected'));
  });

  testWidgets('if the text can\'t be sent, staff can show the code on screen', (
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
                'phone': '+447700900123',
              }),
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

  testWidgets('no SMS service answers: the fallback appears after a while', (
    tester,
  ) async {
    final FakeFirebaseFirestore quiet = FakeFirebaseFirestore();
    MemberCodes.sender = FirestoreCodeSender(
      firestore: () => quiet,
      uid: () => 'store-uid',
    );
    addTearDown(() => MemberCodes.sender = FirestoreCodeSender());
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => verifyMemberCode(context, {
                'name': 'Ann',
                'phone': '+447700900123',
              }),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('member-code-status'))).data,
      contains('by text to •••• 0123'),
    );
    expect(find.byKey(const Key('member-code-fallback')), findsNothing);
    await tester.pump(MemberCodes.noAnswerAfter + const Duration(seconds: 1));
    expect(find.byKey(const Key('member-code-fallback')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  group('Twilio extension status fields', () {
    CodeDeliveryUpdate? read(Map<String, dynamic> data) =>
        FirestoreCodeSender.updateFrom(data);

    test('PENDING / PROCESSING: still queued', () {
      expect(
        read({
          'delivery': {'state': 'PENDING'},
        })!.state,
        CodeDeliveryState.queued,
      );
      expect(
        read({
          'delivery': {'state': 'PROCESSING'},
        })!.state,
        CodeDeliveryState.queued,
      );
      expect(read({'to': '+447700900123'}), isNull);
    });

    test('SUCCESS means sent (accepted by Twilio), not yet delivered', () {
      expect(
        read({
          'delivery': {
            'state': 'SUCCESS',
            'info': {'status': 'queued'},
          },
        })!.state,
        CodeDeliveryState.sent,
      );
    });

    test('the status callback reports delivered or failed', () {
      expect(
        read({
          'delivery': {
            'state': 'SUCCESS',
            'info': {'status': 'delivered'},
          },
        })!.state,
        CodeDeliveryState.delivered,
      );
      final CodeDeliveryUpdate u = read({
        'delivery': {
          'state': 'SUCCESS',
          'info': {'status': 'undelivered'},
        },
      })!;
      expect(u.state, CodeDeliveryState.failed);
      expect(u.message, contains('undelivered'));
    });

    test('ERROR carries the extension\'s errorMessage', () {
      final CodeDeliveryUpdate u = read({
        'delivery': {
          'state': 'ERROR',
          'errorCode': '21211',
          'errorMessage': 'Invalid To number',
        },
      })!;
      expect(u.state, CodeDeliveryState.failed);
      expect(u.message, 'Invalid To number');
      // A lease timeout puts its message outside `delivery`.
      expect(
        read({
          'delivery': {'state': 'ERROR'},
          'errorMessage': 'Message processing lease expired.',
        })!.message,
        'Message processing lease expired.',
      );
    });
  });

  test('a number without its country code is not queued', () async {
    final CodeDelivery d = await sender.send('07700 900123', '111111');
    expect(d.queued, isFalse);
    expect(d.error, contains('country code'));
    expect((await db.collection('sms_messages').get()).docs, isEmpty);
  });

  test('the queued document has exactly the fields the rules allow', () async {
    await sender.send('+44 7700 900123', '222222');
    final Map<String, dynamic> m = (await db.collection('sms_messages').get())
        .docs
        .single
        .data();
    expect(m.keys.toSet(), {'to', 'body', 'type', 'uid', 'createdAt'});
    expect(m['to'], matches(RegExp(r'^\+[1-9][0-9]{7,14}$')));
    expect((m['body'] as String).length, lessThanOrEqualTo(320));
  });
}
