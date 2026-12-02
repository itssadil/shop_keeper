import 'dart:convert';

import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/foundation.dart';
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

/// No `sms:` handler (e.g. Windows without Phone Link); web links open.
class _ConditionalLauncher extends _Launcher {
  @override
  Future<bool> call(Uri uri) async {
    opened.add(uri);
    return uri.scheme != 'sms';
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
      // Spaces as %20, not "+" (some SMS apps show the "+").
      expect(uri.query, startsWith('body=Sonia%20Store%20membership'));
      expect(uri.query, isNot(contains('+')));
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
    Future<CodeDelivery?> choose(WidgetTester tester, Map member) async {
      CodeDelivery? chosen;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (c) => ElevatedButton(
                onPressed: () async =>
                    chosen = await chooseCodeDelivery(c, member),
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

    testWidgets('email only: used straight away, no chooser', (tester) async {
      expect(await choose(tester, {'email': 'ann@b.co'}), CodeDelivery.email);
      expect(find.byKey(const Key('member-channel-chooser')), findsNothing);
    });

    testWidgets('phone only: SMS (with WhatsApp box) and QR, no email', (
      tester,
    ) async {
      await choose(tester, {'phone': '07700900123'});
      expect(find.byKey(const Key('member-channel-chooser')), findsOneWidget);
      expect(find.text('Send via SMS'), findsOneWidget);
      expect(find.text('Send via WhatsApp'), findsOneWidget);
      expect(find.text('QR Code (Scan with Phone)'), findsOneWidget);
      expect(find.text('Send via Email'), findsNothing);
      // The WhatsApp box sits directly under Send via SMS, unchecked.
      final double smsY = tester
          .getTopLeft(find.byKey(const Key('channel-phone')))
          .dy;
      final double boxY = tester
          .getTopLeft(find.byKey(const Key('channel-whatsapp-checkbox')))
          .dy;
      final double qrY = tester
          .getTopLeft(find.byKey(const Key('channel-qr')))
          .dy;
      expect(boxY, greaterThan(smsY));
      expect(qrY, greaterThan(boxY));
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const Key('channel-whatsapp-checkbox')),
            )
            .value,
        isFalse,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('both: SMS, Email and QR', (tester) async {
      await choose(tester, {'phone': '07700900123', 'email': 'ann@b.co'});
      expect(find.byKey(const Key('member-channel-chooser')), findsOneWidget);
      expect(find.text('•••• 0123'), findsOneWidget);
      expect(find.text('a•••@b.co'), findsOneWidget);
      expect(find.byKey(const Key('channel-phone')), findsOneWidget);
      expect(find.byKey(const Key('channel-email')), findsOneWidget);
      expect(find.byKey(const Key('channel-qr')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('Android: no QR option; SMS, WhatsApp box and Email stay', (
      tester,
    ) async {
      await choose(tester, {'phone': '07700900123', 'email': 'ann@b.co'});
      expect(find.byKey(const Key('member-channel-chooser')), findsOneWidget);
      expect(find.byKey(const Key('channel-qr')), findsNothing);
      expect(find.text('QR Code (Scan with Phone)'), findsNothing);
      expect(find.byKey(const Key('channel-phone')), findsOneWidget);
      expect(
        find.byKey(const Key('channel-whatsapp-checkbox')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('channel-email')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('web: the QR option is offered', (tester) async {
      DeviceAppCodeSender.debugOnWeb = true;
      addTearDown(() => DeviceAppCodeSender.debugOnWeb = null);
      await choose(tester, {'phone': '07700900123'});
      expect(find.byKey(const Key('channel-qr')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    Future<CodeDelivery?> pick(
      WidgetTester tester,
      Map member,
      List<String> taps,
    ) async {
      CodeDelivery? chosen;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (c) => ElevatedButton(
                onPressed: () async =>
                    chosen = await chooseCodeDelivery(c, member),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      for (final String key in taps) {
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }
      return chosen;
    }

    testWidgets('SMS by default; the WhatsApp box switches it', (tester) async {
      final Map m = {'phone': '07700900123'};
      expect(await pick(tester, m, ['channel-phone']), CodeDelivery.sms);
      expect(
        await pick(tester, m, ['channel-whatsapp-checkbox', 'channel-phone']),
        CodeDelivery.whatsApp,
      );
      expect(await pick(tester, m, ['channel-qr']), CodeDelivery.qr);
      expect(CodeDelivery.qr.channel, MemberChannel.phone);
      expect(CodeDelivery.whatsApp.channel, MemberChannel.phone);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('WhatsApp and QR links', () {
    test('WhatsApp: api.whatsapp.com with digits-only phone and text', () {
      final Uri uri = DeviceAppCodeSender.whatsAppLinkFor(
        '+44 7700-900123',
        '654321',
      );
      expect(uri.toString(), startsWith('https://api.whatsapp.com/send?'));
      expect(uri.queryParameters['phone'], '447700900123');
      expect(
        uri.queryParameters['text'],
        startsWith('Sonia Store membership code: 654321.'),
      );
      // Spaces as %20, not "+".
      expect(uri.query, contains('text=Sonia%20Store'));
    });

    test('QR payload: SMSTO:<number>:<message>', () {
      expect(
        DeviceAppCodeSender.qrPayload('+44 7700 900123', '111222'),
        startsWith('SMSTO:+447700900123:Sonia Store membership code: 111222.'),
      );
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
      CodeDelivery delivery, {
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
                    delivery,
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
      // Unfold the message & link details (folded unless nothing opened).
      if (find.byKey(const Key('member-code-message')).evaluate().isEmpty) {
        await tester.tap(find.byKey(const Key('member-code-details')));
        await tester.pumpAndSettle();
      }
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
      await openDialog(tester, CodeDelivery.email, onResult: (r) => result = r);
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
      await openDialog(tester, CodeDelivery.sms);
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
        CodeDelivery.sms,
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
      await openDialog(tester, CodeDelivery.sms, onResult: (r) => result = r);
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
      await openDialog(tester, CodeDelivery.email);
      await tester.tap(find.byKey(const Key('member-code-link')));
      await tester.pumpAndSettle();
      expect(launch.opened, hasLength(2));
      expect(launch.opened[0], launch.opened[1]);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('Send via WhatsApp box: SMS button opens WhatsApp', (
      tester,
    ) async {
      final _Launcher launch = _Launcher();
      MemberCodes.sender = DeviceAppCodeSender(launch: launch.call);
      await openDialog(
        tester,
        CodeDelivery.sms,
        member: {'name': 'Ann', 'phone': '+44 7700 900123'},
      );
      expect(launch.opened.single.scheme, 'sms');
      // Unchecked by default; checking it makes Send via SMS use WhatsApp.
      expect(
        tester.widget<Checkbox>(find.byKey(const Key('whatsapp-toggle'))).value,
        isFalse,
      );
      await tester.tap(find.byKey(const Key('whatsapp-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('send-via-phone')));
      await tester.pumpAndSettle();
      final Uri wa = launch.opened.last;
      expect(wa.host, 'api.whatsapp.com');
      expect(wa.queryParameters['phone'], '447700900123');
      final String message = shownMessage(tester);
      expect(wa.queryParameters['text'], message);
      expect(shownLink(tester), wa.toString());
      expect(find.text('WhatsApp link'), findsOneWidget);
      expect(status(tester), contains('WhatsApp is open'));
      expect(find.byKey(const Key('copy-link')), findsOneWidget);
      expect(find.byKey(const Key('copy-message')), findsOneWidget);
      // The code in the WhatsApp message confirms the member.
      bool? result;
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await openDialog(
        tester,
        CodeDelivery.whatsApp,
        member: {'name': 'Ann', 'phone': '07700900123'},
        onResult: (r) => result = r,
      );
      expect(launch.opened.last.host, 'api.whatsapp.com');
      expect(status(tester), contains('country code'));
      final String code = RegExp(r'code: (\d{6})\.')
          .firstMatch(shownMessage(tester))!
          .group(1)!;
      await tester.enterText(find.byKey(const Key('member-code-field')), code);
      await tester.tap(find.byKey(const Key('member-code-confirm')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('QR Code: a qrCode BarcodeWidget with the SMS payload', (
      tester,
    ) async {
      final _Launcher launch = _Launcher();
      MemberCodes.sender = DeviceAppCodeSender(launch: launch.call);
      await openDialog(tester, CodeDelivery.qr);
      expect(launch.opened, isEmpty, reason: 'scanned, not launched');
      expect(find.byKey(const Key('send-via-qr')), findsOneWidget);
      final BarcodeWidget qr = tester.widget<BarcodeWidget>(
        find.descendant(
          of: find.byKey(const Key('member-code-qr')),
          matching: find.byType(BarcodeWidget),
        ),
      );
      expect(qr.barcode.name, Barcode.qrCode().name);
      expect(utf8.decode(qr.data), 'SMSTO:07700900123:${shownMessage(tester)}');
      final Container box = tester.widget<Container>(
        find.byKey(const Key('member-code-qr')),
      );
      expect((box.decoration! as BoxDecoration).color, Colors.white);
      expect(status(tester), contains('Scan the QR code'));
      // The SMS link and message are there too.
      expect(shownLink(tester), startsWith('sms:07700900123?body='));
      expect(find.byKey(const Key('copy-message')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('web: after Send via SMS the QR code shows too', (
      tester,
    ) async {
      DeviceAppCodeSender.debugOnWeb = true;
      addTearDown(() => DeviceAppCodeSender.debugOnWeb = null);
      final _Launcher launch = _Launcher(); // browsers always say "opened"
      MemberCodes.sender = DeviceAppCodeSender(launch: launch.call);
      await openDialog(tester, CodeDelivery.sms);
      expect(launch.opened.single.scheme, 'sms');
      expect(find.byKey(const Key('member-code-qr')), findsOneWidget);
      expect(find.byKey(const Key('open-google-messages')), findsOneWidget);
      expect(status(tester), contains('Nothing opened? Scan the QR code'));
      expect(shownLink(tester), startsWith('sms:'));
      // Email does not show the QR code.
      await tester.tap(find.byKey(const Key('send-via-email')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('member-code-qr')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('Windows: after Send via SMS the QR code shows too', (
      tester,
    ) async {
      // e.g. a browser registered as the sms: handler says "opened".
      final _Launcher launch = _Launcher();
      MemberCodes.sender = DeviceAppCodeSender(launch: launch.call);
      await openDialog(tester, CodeDelivery.sms);
      expect(launch.opened.single.scheme, 'sms');
      expect(find.byKey(const Key('member-code-qr')), findsOneWidget);
      expect(find.byKey(const Key('open-google-messages')), findsOneWidget);
      expect(status(tester), contains('Nothing opened? Scan the QR code'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('not web: a text that opened shows no QR code', (tester) async {
      MemberCodes.sender = DeviceAppCodeSender(launch: _Launcher().call);
      await openDialog(tester, CodeDelivery.sms);
      expect(find.byKey(const Key('member-code-qr')), findsNothing);
      expect(status(tester), contains('ready in the messaging app'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    final Map<String, Future<bool> Function(Uri)> androidLaunchers = {
      'opens': (_) async => true,
      'cannot open (false)': (_) async => false,
      'throws': (_) async => throw Exception('no handler'),
    };
    for (final MapEntry<String, Future<bool> Function(Uri)> e
        in androidLaunchers.entries) {
      testWidgets('Android: no QR code when the text ${e.key}', (tester) async {
        MemberCodes.sender = DeviceAppCodeSender(launch: e.value);
        await openDialog(tester, CodeDelivery.sms);
        expect(find.byKey(const Key('send-via-qr')), findsNothing);
        expect(find.byKey(const Key('member-code-qr')), findsNothing);
        expect(find.byType(BarcodeWidget), findsNothing);
        expect(find.byKey(const Key('open-google-messages')), findsNothing);
        // SMS (with the WhatsApp box), Email, link and message remain.
        expect(find.byKey(const Key('send-via-phone')), findsOneWidget);
        expect(find.byKey(const Key('whatsapp-toggle')), findsOneWidget);
        expect(find.byKey(const Key('send-via-email')), findsOneWidget);
        expect(shownLink(tester), startsWith('sms:'));
        expect(find.byKey(const Key('copy-message')), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }

    testWidgets('Android: asked for a QR code, it opens a text instead', (
      tester,
    ) async {
      final _Launcher launch = _Launcher();
      MemberCodes.sender = DeviceAppCodeSender(launch: launch.call);
      await openDialog(tester, CodeDelivery.qr);
      expect(launch.opened.single.scheme, 'sms');
      expect(find.byType(BarcodeWidget), findsNothing);
      expect(status(tester), contains('ready in the messaging app'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    for (final TargetPlatform platform in [
      TargetPlatform.windows,
      TargetPlatform.android,
    ]) {
      testWidgets('no sms: handler on ${platform.name}', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          final _Launcher launch = _ConditionalLauncher();
          MemberCodes.sender = DeviceAppCodeSender(launch: launch.call);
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
          await openDialog(tester, CodeDelivery.sms);
          if (platform == TargetPlatform.windows) {
            // Phone Link missing: Google Messages for web, message copied,
            // QR code on screen, link and message still there.
            expect(launch.opened.map((u) => u.toString()), [
              startsWith('sms:'),
              'https://messages.google.com/web',
            ]);
            expect(copied, shownMessage(tester));
            expect(status(tester), contains('Google Messages for web is open'));
            expect(find.byKey(const Key('member-code-qr')), findsOneWidget);
            expect(find.byKey(const Key('open-google-messages')), findsOne);
            expect(shownLink(tester), startsWith('sms:'));
            expect(find.byKey(const Key('copy-link')), findsOneWidget);
            // The Google Messages button opens it again.
            await tester.tap(find.byKey(const Key('open-google-messages')));
            await tester.pumpAndSettle();
            expect(launch.opened.last, DeviceAppCodeSender.googleMessagesWeb);
          } else {
            // Android: no web fallback, just the reason and the message.
            expect(launch.opened.single.scheme, 'sms');
            expect(status(tester), contains('No messaging app'));
            expect(find.byKey(const Key('member-code-qr')), findsNothing);
            expect(find.byKey(const Key('open-google-messages')), findsNothing);
          }
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
        } finally {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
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
