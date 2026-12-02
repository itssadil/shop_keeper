import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/member_card_view.dart';
import 'package:shopkeeper/members/members_screen.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Bronze / Gold cards last a set number of days, then go back to Blue.
void main() {
  const MembershipPolicy tiers = MembershipPolicy(
    membershipOn: true,
    bronzeOn: true,
    bronzePrice: 10,
    bronzeExtra: 5,
    goldOn: true,
    goldPrice: 25,
    goldExtra: 5,
  );
  final DateTime now = DateTime(2026, 12, 2, 10);

  Map<String, dynamic> member([MemberTier tier = MemberTier.blue]) => {
    'name': 'Ann',
    'phone': '07700900123',
    'barcode': 'm-111',
    'tier': tier.name,
  };

  setUp(() {
    Cart.cart.clear();
    Cart.member = null;
    Members.members.clear();
    Membership.policy.value = tiers;
  });

  group('Policy', () {
    test('Bronze and Gold last 365 days by default', () {
      const MembershipPolicy p = MembershipPolicy();
      expect(p.bronzeDays, 365);
      expect(p.goldDays, 365);
      expect(MembershipPolicy.fromJson(const {}).bronzeDays, 365);
      expect(MembershipPolicy.fromJson(const {'goldDays': 0}).goldDays, 365);
    });

    test('custom days survive JSON (settings and Firestore)', () {
      final MembershipPolicy p = tiers.copyWith(bronzeDays: 30, goldDays: 90);
      expect(p.daysOf(MemberTier.bronze), 30);
      expect(p.daysOf(MemberTier.gold), 90);
      final MembershipPolicy back = MembershipPolicy.fromJson(p.toJson());
      expect(back.bronzeDays, 30);
      expect(back.goldDays, 90);
    });

    test('days must be 1 or more', () {
      expect(Membership.setPolicy(bronzeDays: 0), contains('Bronze'));
      expect(Membership.setPolicy(goldDays: -5), contains('Gold'));
      expect(Membership.setPolicy(bronzeDays: 7, goldDays: 14), isNull);
      expect(Membership.policy.value.bronzeDays, 7);
      expect(Membership.policy.value.goldDays, 14);
    });
  });

  group('Buying a card', () {
    test('records expiresAt = purchase + the tier\'s days', () {
      Membership.policy.value = tiers.copyWith(bronzeDays: 30, goldDays: 60);
      final Map<String, dynamic> m = member();
      expect(Membership.upgrade(m, MemberTier.bronze, now: now), isTrue);
      expect(m['tier'], 'bronze');
      expect(Membership.expiresAt(m), now.add(const Duration(days: 30)));
      // Upgrading to Gold counts Gold's days from now.
      final DateTime later = now.add(const Duration(days: 10));
      expect(Membership.upgrade(m, MemberTier.gold, now: later), isTrue);
      expect(m['tier'], 'gold');
      expect(Membership.expiresAt(m), later.add(const Duration(days: 60)));
    });

    test('renewing the same card adds its days to the current expiry', () {
      final Map<String, dynamic> m = member();
      Membership.upgrade(m, MemberTier.gold, now: now);
      final DateTime first = Membership.expiresAt(m)!;
      final DateTime later = now.add(const Duration(days: 100));
      expect(Membership.upgrade(m, MemberTier.gold, now: later), isTrue);
      expect(Membership.expiresAt(m), first.add(const Duration(days: 365)));
    });

    test('a lower card than the active one changes nothing', () {
      final Map<String, dynamic> m = member();
      Membership.upgrade(m, MemberTier.gold, now: now);
      expect(Membership.upgrade(m, MemberTier.bronze, now: now), isFalse);
      expect(m['tier'], 'gold');
    });

    test('an expired Gold member can buy Bronze', () {
      final Map<String, dynamic> m = member();
      Membership.upgrade(m, MemberTier.gold, now: now);
      final DateTime later = now.add(const Duration(days: 400));
      expect(Membership.upgrade(m, MemberTier.bronze, now: later), isTrue);
      expect(m['tier'], 'bronze');
      expect(Membership.expiresAt(m), later.add(const Duration(days: 365)));
    });
  });

  group('Expiry', () {
    test('past expiresAt the card counts as Blue, then is saved as Blue', () {
      final Map<String, dynamic> m = member();
      Membership.upgrade(m, MemberTier.gold, now: now);
      final DateTime after = now.add(const Duration(days: 366));
      expect(Membership.tierOf(m, now: now), MemberTier.gold);
      expect(Membership.tierOf(m, now: after), MemberTier.blue);
      expect(Membership.expireIfDue(m, now: now), isFalse);
      expect(Membership.expireIfDue(m, now: after), isTrue);
      expect(m['tier'], 'blue');
      expect(m['expiresAt'], isNull);
      expect(m['expiredAt'], isNotNull);
      expect(Membership.expireIfDue(m, now: after), isFalse);
    });

    test('a card bought before expiry existed gets its days from now', () {
      final Map<String, dynamic> m = member(MemberTier.bronze);
      expect(Membership.expireIfDue(m, now: now), isTrue);
      expect(m['tier'], 'bronze');
      expect(Membership.expiresAt(m), now.add(const Duration(days: 365)));
    });

    test('expireDue checks every member and the one on the sale', () {
      final Map<String, dynamic> a = member();
      final Map<String, dynamic> b = member();
      Membership.upgrade(a, MemberTier.gold, now: now);
      Membership.upgrade(
        b,
        MemberTier.bronze,
        now: now.add(const Duration(days: 300)),
      );
      Members.members.addAll([a, b, member()]);
      final Map<String, dynamic> onSale = Map.of(a);
      Cart.member = onSale;
      final DateTime after = now.add(const Duration(days: 370));
      expect(Membership.expireDue(now: after), 1);
      expect(a['tier'], 'blue');
      expect(b['tier'], 'bronze');
      expect(onSale['tier'], 'blue');
    });

    test('labels: days left and the date; valid thru on the card', () {
      final Map<String, dynamic> m = member();
      Membership.upgrade(m, MemberTier.gold, now: now);
      expect(
        Membership.expiryLabel(m, now: now),
        'Expires in 365 days (2 Dec 2027)',
      );
      expect(
        Membership.expiryLabel(m, now: DateTime(2027, 12, 1, 9)),
        'Expires in 1 day (2 Dec 2027)',
      );
      expect(validThruOf(m, now: now), '12/27');
      expect(Membership.expiryLabel(member(), now: now), isNull);
      expect(validThruOf(member(), now: now), '');
    });
  });

  testWidgets('member rows and the card show the expiry', (tester) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final Map<String, dynamic> m = member();
    Membership.upgrade(m, MemberTier.gold);
    Members.members.add(m);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const MembersScreen()),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('member-expiry-m-111'))).data,
      startsWith('Expires in 365 days'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: MemberCardView(card: memberCardInfo(m))),
      ),
    );
    expect(find.textContaining('VALID THRU'), findsOneWidget);
  });

  testWidgets('MembersScreen puts an expired card back on Blue', (
    tester,
  ) async {
    final Map<String, dynamic> m = member(MemberTier.gold)
      ..['expiresAt'] = DateTime.now()
          .subtract(const Duration(days: 1))
          .toUtc()
          .toIso8601String();
    Members.members.add(m);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const MembersScreen()),
    );
    await tester.pumpAndSettle();
    expect(m['tier'], 'blue');
    expect(find.byKey(const Key('member-expiry-m-111')), findsNothing);
  });

  testWidgets('policy dialog: Expiry (days) for Bronze and Gold', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (c) => ElevatedButton(
              onPressed: () => showMembershipPolicyDialog(c),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    TextField field(String key) =>
        tester.widget<TextField>(find.byKey(Key(key)));
    expect(field('bronze-days').controller!.text, '365');
    expect(field('gold-days').controller!.text, '365');
    expect(field('bronze-days').decoration!.labelText, 'Expiry (days)');

    await tester.enterText(find.byKey(const Key('gold-days')), '0');
    await tester.tap(find.byKey(const Key('policy-save')));
    await tester.pump();
    expect(find.byKey(const Key('policy-error')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('bronze-days')), '30');
    await tester.enterText(find.byKey(const Key('gold-days')), '180');
    await tester.tap(find.byKey(const Key('policy-save')));
    await tester.pumpAndSettle();
    expect(Membership.policy.value.bronzeDays, 30);
    expect(Membership.policy.value.goldDays, 180);
    expect(Membership.policy.value.bronzePrice, 10);
  });
}
