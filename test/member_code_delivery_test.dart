import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/member_codes.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Records the links url_launcher would open.
class _Launcher {
  _Launcher({this.opens = true});
  final bool opens;
  final List<Uri> opened = [];

  Future<bool> call(Uri uri) async {
    opened.add(uri);
    return opens;
  }
}

/// A sender that remembers the code it was asked to send.
class _RecordingSender implements MemberCodeSender {
  _RecordingSender(this.inner);
  final MemberCodeSender inner;
  String? code;

  @override
  Future<String?> send(MemberChannel c, String address, String code) {
    this.code = code;
    return inner.send(c, address, code);
  }
}

void main() {
  setUp(() {
    StoreProfileState.notifier.value = const StoreProfile(name: 'Sonia Store');
  });

  tearDown(() => MemberCodes.sender = const DeviceAppCodeSender());

  group('url_launcher links', () {
    test('phone: an sms: link to the number with the code', () async {
      final _Launcher launch = _Launcher();
      final String? problem = await DeviceAppCodeSender(launch: launch.call)
          .send(MemberChannel.phone, '+880 1712-345667', '654321');
      expect(problem, isNull);
      final Uri uri = launch.opened.single;
      expect(uri.scheme, 'sms');
      expect(uri.path, '+8801712345667');
      expect(
        uri.queryParameters['body'],
        startsWith('Sonia Store membership code: 654321.'),
      );
    });

    test('email: a mailto: link with subject and body', () async {
      final _Launcher launch = _Launcher();
      await DeviceAppCodeSender(launch: launch.call)
          .send(MemberChannel.email, ' ann@example.com ', '123456');
      final Uri uri = launch.opened.single;
      expect(uri.scheme, 'mailto');
      expect(uri.path, 'ann@example.com');
      // mailto uses %20 for spaces, not "+".
      expect(uri.query, contains('subject=Sonia%20Store%20membership%20code'));
      expect(uri.query, isNot(contains('+')));
      expect(Uri.decodeComponent(uri.query), contains('code: 123456.'));
    });

    test('no app to open the link: a clear reason', () async {
      final _Launcher launch = _Launcher(opens: false);
      final DeviceAppCodeSender sender = DeviceAppCodeSender(
        launch: launch.call,
      );
      expect(
        await sender.send(MemberChannel.phone, '07700900123', '1'),
        contains('No messaging app'),
      );
      expect(
        await sender.send(MemberChannel.email, 'a@b.co', '1'),
        contains('No email app'),
      );
    });

    test('a launcher error is reported, not thrown', () async {
      final String? problem = await DeviceAppCodeSender(
        launch: (_) async => throw Exception('boom'),
      ).send(MemberChannel.phone, '07700900123', '1');
      expect(problem, contains('No messaging app'));
    });

    test('no address: nothing is opened', () async {
      final _Launcher launch = _Launcher();
      final DeviceAppCodeSender sender = DeviceAppCodeSender(
        launch: launch.call,
      );
      expect(
        await sender.send(MemberChannel.phone, ' ', '1'),
        contains('no phone number'),
      );
      expect(
        await sender.send(MemberChannel.email, '', '1'),
        contains('no email address'),
      );
      expect(launch.opened, isEmpty);
    });
  });

  group('Channel choice', () {
    Future<MemberChannel?> choose(WidgetTester tester, Map member) async {
      MemberChannel? chosen;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (c) => ElevatedButton(
                onPressed: () async =>
                    chosen = await chooseMemberChannel(c, member),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return chosen;
    }

    testWidgets('one way: used straight away, no chooser', (tester) async {
      expect(
        await choose(tester, {'phone': '07700900123'}),
        MemberChannel.phone,
      );
      expect(find.byKey(const Key('member-channel-chooser')), findsNothing);
    });

    testWidgets('both: phone or email chooser', (tester) async {
      await choose(tester, {'phone': '07700900123', 'email': 'ann@b.co'});
      expect(find.byKey(const Key('member-channel-chooser')), findsOneWidget);
      expect(find.text('•••• 0123'), findsOneWidget);
      expect(find.text('a•••@b.co'), findsOneWidget);
    });
  });

  group('Code dialog', () {
    Future<void> openDialog(
      WidgetTester tester,
      MemberChannel channel, {
      void Function(bool)? onResult,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  final bool ok = await verifyMemberCode(context, {
                    'name': 'Ann',
                    'phone': '07700900123',
                    'email': 'ann@example.com',
                  }, channel);
                  onResult?.call(ok);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    String status(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const Key('member-code-status'))).data!;

    testWidgets('opened in the app: staff tap Send there; code confirms', (
      tester,
    ) async {
      final _Launcher launch = _Launcher();
      final _RecordingSender sender = _RecordingSender(
        DeviceAppCodeSender(launch: launch.call),
      );
      MemberCodes.sender = sender;
      bool? result;
      await openDialog(
        tester,
        MemberChannel.email,
        onResult: (r) => result = r,
      );
      expect(launch.opened.single.scheme, 'mailto');
      expect(status(tester), contains('email app: tap Send'));
      // The on-screen code is always on offer.
      expect(find.byKey(const Key('member-code-fallback')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('member-code-field')),
        sender.code!,
      );
      await tester.tap(find.byKey(const Key('member-code-confirm')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('no messaging app: the reason, and the code on screen', (
      tester,
    ) async {
      final _RecordingSender sender = _RecordingSender(
        DeviceAppCodeSender(launch: _Launcher(opens: false).call),
      );
      MemberCodes.sender = sender;
      bool? result;
      await openDialog(
        tester,
        MemberChannel.phone,
        onResult: (r) => result = r,
      );
      expect(status(tester), contains('No messaging app'));
      await tester.tap(find.byKey(const Key('member-code-fallback')));
      await tester.pump();
      expect(find.text('Code: ${sender.code}'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('member-code-field')),
        sender.code!,
      );
      await tester.tap(find.byKey(const Key('member-code-confirm')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('Send again opens a new message with a new code', (
      tester,
    ) async {
      final _Launcher launch = _Launcher();
      final _RecordingSender sender = _RecordingSender(
        DeviceAppCodeSender(launch: launch.call),
      );
      MemberCodes.sender = sender;
      await openDialog(tester, MemberChannel.phone);
      final String first = sender.code!;
      await tester.tap(find.text('Send again'));
      await tester.pumpAndSettle();
      expect(launch.opened, hasLength(2));
      // The first code no longer works (unless the new one happens to match).
      await tester.enterText(find.byKey(const Key('member-code-field')), first);
      await tester.tap(find.byKey(const Key('member-code-confirm')));
      await tester.pumpAndSettle();
      if (first != sender.code) {
        expect(find.byKey(const Key('member-code-error')), findsOneWidget);
      }
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });
  });
}
