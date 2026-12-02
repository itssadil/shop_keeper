import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shopkeeper/members/member_codes.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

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

  group('openLink', () {
    late _FakeUrlLauncher fake;
    late UrlLauncherPlatform original;

    setUp(() {
      original = UrlLauncherPlatform.instance;
      fake = _FakeUrlLauncher();
      UrlLauncherPlatform.instance = fake;
    });

    tearDown(() => UrlLauncherPlatform.instance = original);

    test('launches straight away, never asks canLaunchUrl first', () async {
      fake.canLaunchAnswer = false; // e.g. Android 11+ without <queries>
      final Uri link = DeviceAppCodeSender.linkFor(
        MemberChannel.phone,
        '+8801712345667',
        '123456',
      );
      expect(await DeviceAppCodeSender.openLink(link), isTrue);
      expect(fake.canLaunchCalls, 0);
      expect(fake.launched.single, link.toString());
    });

    test('a launch failure is reported as false, not thrown', () async {
      fake.throwOnLaunch = true;
      expect(
        await DeviceAppCodeSender.openLink(Uri.parse('mailto:a@b.co')),
        isFalse,
      );
    });
  });

  group('Code dialog', () {
    Future<void> openDialog(
      WidgetTester tester,
      MemberChannel channel, {
      Map? member,
      void Function(bool)? onResult,
    }) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  final bool ok = await verifyMemberCode(
                    context,
                    member ??
                        {
                          'name': 'Ann',
                          'phone': '07700900123',
                          'email': 'ann@example.com',
                        },
                    channel,
                  );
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

    String shownMessage(WidgetTester tester) => tester
        .widget<SelectableText>(
          find.descendant(
            of: find.byKey(const Key('member-code-message')),
            matching: find.byType(SelectableText),
          ),
        )
        .data!;

    String shownLink(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const Key('member-code-link')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    testWidgets('email: app opens; link and full message are on screen', (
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
      // The full message, code included, readable on screen.
      expect(shownMessage(tester), contains('code: ${sender.code}.'));
      expect(shownMessage(tester), startsWith('Sonia Store membership code'));
      // The tappable mailto: link.
      expect(shownLink(tester), startsWith('mailto:ann@example.com?'));
      expect(shownLink(tester), launch.opened.single.toString());
      expect(find.byKey(const Key('copy-message')), findsOneWidget);
      expect(find.byKey(const Key('copy-link')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('member-code-field')),
        sender.code!,
      );
      await tester.tap(find.byKey(const Key('member-code-confirm')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('both ways: Send via SMS and Send via Email buttons', (
      tester,
    ) async {
      final _Launcher launch = _Launcher();
      final _RecordingSender sender = _RecordingSender(
        DeviceAppCodeSender(launch: launch.call),
      );
      MemberCodes.sender = sender;
      await openDialog(tester, MemberChannel.phone);
      expect(find.byKey(const Key('send-via-phone')), findsOneWidget);
      expect(find.byKey(const Key('send-via-email')), findsOneWidget);
      expect(find.text('Send via SMS'), findsOneWidget);
      expect(find.text('Send via Email'), findsOneWidget);
      expect(shownLink(tester), startsWith('sms:07700900123?body='));

      // Switch to email: a new code, the mailto: link and its message.
      final String smsCode = sender.code!;
      await tester.tap(find.byKey(const Key('send-via-email')));
      await tester.pumpAndSettle();
      expect(launch.opened.map((u) => u.scheme), ['sms', 'mailto']);
      expect(shownLink(tester), startsWith('mailto:'));
      expect(shownMessage(tester), contains('code: ${sender.code}.'));
      if (smsCode != sender.code) {
        await tester.enterText(
          find.byKey(const Key('member-code-field')),
          smsCode,
        );
        await tester.tap(find.byKey(const Key('member-code-confirm')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('member-code-error')), findsOneWidget);
      }
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('phone only: just Send via SMS (to send again)', (
      tester,
    ) async {
      MemberCodes.sender = DeviceAppCodeSender(launch: _Launcher().call);
      await openDialog(
        tester,
        MemberChannel.phone,
        member: {'name': 'Ann', 'phone': '07700900123'},
      );
      expect(find.byKey(const Key('send-via-phone')), findsOneWidget);
      expect(find.byKey(const Key('send-via-email')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('no messaging app: the message is still on screen to copy', (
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
      expect(shownMessage(tester), contains(sender.code!));

      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.byKey(const Key('copy-message')));
      await tester.pumpAndSettle();
      expect(copied, shownMessage(tester));
      expect(find.text('Message copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Copy Message'), findsOneWidget);
      await tester.tap(find.byKey(const Key('copy-link')));
      await tester.pumpAndSettle();
      expect(copied, startsWith('sms:'));

      await tester.enterText(
        find.byKey(const Key('member-code-field')),
        sender.code!,
      );
      await tester.tap(find.byKey(const Key('member-code-confirm')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('tapping the link opens it again', (tester) async {
      final _Launcher launch = _Launcher();
      MemberCodes.sender = DeviceAppCodeSender(launch: launch.call);
      await openDialog(tester, MemberChannel.email);
      await tester.tap(find.byKey(const Key('member-code-link')));
      await tester.pumpAndSettle();
      expect(launch.opened, hasLength(2));
      expect(launch.opened[0], launch.opened[1]);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });
  });
}

/// A url_launcher platform that records calls.
class _FakeUrlLauncher extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  bool canLaunchAnswer = true;
  bool throwOnLaunch = false;
  int canLaunchCalls = 0;
  final List<String> launched = [];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async {
    canLaunchCalls++;
    return canLaunchAnswer;
  }

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    if (throwOnLaunch) throw Exception('no handler');
    launched.add(url);
    return true;
  }

  @override
  Future<bool> launch(
    String url, {
    required bool useSafariVC,
    required bool useWebView,
    required bool enableJavaScript,
    required bool enableDomStorage,
    required bool universalLinksOnly,
    required Map<String, String> headers,
    String? webOnlyWindowName,
  }) async {
    if (throwOnLaunch) throw Exception('no handler');
    launched.add(url);
    return true;
  }
}
