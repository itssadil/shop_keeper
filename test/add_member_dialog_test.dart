import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/member_codes.dart';
import 'package:shopkeeper/members/members_screen.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Records codes instead of opening SMS / email apps.
class _FakeSender implements MemberCodeSender {
  final List<String> codes = [];

  @override
  Future<String?> send(MemberChannel c, String address, String code) async {
    codes.add(code);
    return null;
  }
}

/// The "Add New Member" dialog.
void main() {
  setUp(() {
    Members.members.clear();
    Membership.policy.value = const MembershipPolicy(membershipOn: true);
    MemberCodes.sender = _FakeSender();
  });

  tearDown(() => MemberCodes.sender = const DeviceAppCodeSender());

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (c) => ElevatedButton(
              onPressed: () => registerMember(c),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  InputDecoration decorationOf(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(Key(key))).decoration!;

  testWidgets('clear title, subtitle, labels, examples and actions', (
    tester,
  ) async {
    await open(tester, const Size(1280, 900));
    expect(find.text('Add New Member'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('add-member-subtitle'))).data,
      'Starts on the free Blue tier. Enter a phone number or email to send '
      'a verification code.',
    );
    expect(find.textContaining('Card m-'), findsOneWidget);

    final InputDecoration name = decorationOf(tester, 'member-name');
    expect(name.labelText, 'Full name');
    final InputDecoration phone = decorationOf(tester, 'member-phone');
    expect(phone.labelText, 'Phone (Optional)');
    expect(phone.hintText, '+44 7700 900123');
    final InputDecoration email = decorationOf(tester, 'member-email');
    expect(email.labelText, 'Email (Optional)');
    expect(email.hintText, 'name@example.com');
    expect(find.text('Phone or email required'), findsOneWidget);

    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Continue & Verify'), findsOneWidget);

    // No wider than 420 px of content on a desktop window.
    final double width = tester
        .getSize(find.byKey(const Key('member-name')))
        .width;
    expect(width, lessThanOrEqualTo(420));
    expect(width, greaterThan(300));
    // Comfortable spacing between the fields.
    final double gap =
        tester.getTopLeft(find.byKey(const Key('member-email'))).dy -
        tester.getBottomLeft(find.byKey(const Key('member-phone'))).dy;
    expect(gap, inInclusiveRange(12, 16));
  });

  testWidgets('fits a small phone, also with the keyboard up', (tester) async {
    await open(tester, const Size(320, 640));
    expect(tester.takeException(), isNull);
    expect(find.text('Continue & Verify'), findsOneWidget);
    // The on-screen keyboard takes half the screen: still no overflow.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('member-email')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('friendly errors under the field they belong to', (tester) async {
    await open(tester, const Size(1280, 900));
    await tester.tap(find.byKey(const Key('member-submit')));
    await tester.pumpAndSettle();
    expect(decorationOf(tester, 'member-name').errorText, contains('name'));
    expect(
      tester.widget<Text>(find.byKey(const Key('member-contact-helper'))).data,
      'Enter a phone number, an email address, or both.',
    );

    // Typing fixes clear the errors.
    await tester.enterText(find.byKey(const Key('member-name')), 'Ann');
    await tester.pump();
    expect(decorationOf(tester, 'member-name').errorText, isNull);

    await tester.enterText(find.byKey(const Key('member-phone')), 'abc');
    await tester.pump();
    expect(find.text('Phone or email required'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('member-email')), 'ann@');
    await tester.tap(find.byKey(const Key('member-submit')));
    await tester.pumpAndSettle();
    expect(
      decorationOf(tester, 'member-phone').errorText,
      'The phone number doesn\'t look right.',
    );
    expect(
      decorationOf(tester, 'member-email').errorText,
      'The email address doesn\'t look right.',
    );
    expect(find.byKey(const Key('member-channel-chooser')), findsNothing);

    // A number another member uses.
    Members.members.add({'name': 'Bo', 'phone': '+447700900123'});
    await tester.enterText(
      find.byKey(const Key('member-phone')),
      '+44 7700 900123',
    );
    await tester.enterText(find.byKey(const Key('member-email')), '');
    await tester.tap(find.byKey(const Key('member-submit')));
    await tester.pumpAndSettle();
    expect(
      decorationOf(tester, 'member-phone').errorText,
      'A member with this phone number already exists.',
    );
  });

  testWidgets('Continue & Verify opens the verification step', (tester) async {
    await open(tester, const Size(1280, 900));
    await tester.enterText(find.byKey(const Key('member-name')), 'Ann');
    await tester.enterText(
      find.byKey(const Key('member-email')),
      'ann@example.com',
    );
    await tester.tap(find.byKey(const Key('member-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add-member-dialog')), findsNothing);
    expect(find.byKey(const Key('member-code-dialog')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(Members.members, isEmpty);
  });

  Future<void> toConfirm(WidgetTester tester, Size size) async {
    await open(tester, size);
    await tester.enterText(find.byKey(const Key('member-name')), 'Ann Lee');
    await tester.enterText(
      find.byKey(const Key('member-email')),
      'ann@example.com',
    );
    await tester.tap(find.byKey(const Key('member-submit')));
    await tester.pumpAndSettle();
  }

  testWidgets('Confirm New Member: header, summary, delivery, code, actions', (
    tester,
  ) async {
    await toConfirm(tester, const Size(1280, 900));
    expect(find.text('Confirm New Member'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('member-code-intro'))).data,
      contains('activate their card'),
    );
    // Who and where.
    expect(
      tester.widget<Text>(find.byKey(const Key('member-code-name'))).data,
      'Ann Lee',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('member-code-card'))).data,
      startsWith('Card m-'),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('member-code-destination')))
          .data,
      contains('@example.com'),
    );
    // Delivery and folded message details with Copy Message in reach.
    expect(find.byKey(const Key('send-via-email')), findsOneWidget);
    expect(find.byKey(const Key('copy-message')), findsOneWidget);
    expect(find.byKey(const Key('member-code-message')), findsNothing);
    await tester.tap(find.byKey(const Key('member-code-details')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('member-code-message')), findsOneWidget);
    expect(find.byKey(const Key('copy-link')), findsOneWidget);
    // The code field.
    final TextField code = tester.widget<TextField>(
      find.byKey(const Key('member-code-field')),
    );
    expect(code.decoration!.labelText, '6-digit code');
    expect(code.maxLength, 6);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Confirm & Activate'), findsOneWidget);
    // No wider than 420 px.
    expect(
      tester.getSize(find.byKey(const Key('member-code-field'))).width,
      lessThanOrEqualTo(420),
    );

    // A wrong code: an inline error, cleared by typing.
    final String right = (MemberCodes.sender as _FakeSender).codes.last;
    await tester.enterText(
      find.byKey(const Key('member-code-field')),
      right == '000000' ? '111111' : '000000',
    );
    await tester.tap(find.byKey(const Key('member-code-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('member-code-error')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('member-code-field')), '1');
    await tester.pump();
    expect(find.byKey(const Key('member-code-error')), findsNothing);

    // Cancel: nobody is saved.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(Members.members, isEmpty);
  });

  testWidgets('Confirm New Member fits a small phone with the keyboard up', (
    tester,
  ) async {
    await toConfirm(tester, const Size(320, 640));
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('member-code-details')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('member-code-field')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Confirm & Activate'), findsOneWidget);
  });

  testWidgets('Confirm & Activate with the right code adds the member', (
    tester,
  ) async {
    await toConfirm(tester, const Size(1280, 900));
    await tester.enterText(
      find.byKey(const Key('member-code-field')),
      (MemberCodes.sender as _FakeSender).codes.last,
    );
    await tester.tap(find.text('Confirm & Activate'));
    await tester.pumpAndSettle();
    expect(Members.members.single['name'], 'Ann Lee');
    expect(Members.members.single['tier'], anyOf(isNull, 'blue'));
  });
}
