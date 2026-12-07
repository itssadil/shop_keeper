import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/customer_display/display_pairing.dart';
import 'package:shopkeeper/customer_display/pairing_widgets.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:url_launcher/url_launcher.dart';

/// The Customer View link for [tillId] in this browser (web only): opens
/// the same app at `#/customer-view?tillId=…`.
String? customerViewLink(String tillId) {
  if (!kIsWeb) return null;
  final Uri base = Uri.base;
  return '${base.origin}${base.path}#${AppRoutes.customerView}'
      '?tillId=${Uri.encodeQueryComponent(tillId)}';
}

/// Opens the Customer View for [tillId] on this device.
void openCustomerView(BuildContext context, String tillId) {
  Navigator.of(context).pushNamed(
    '${AppRoutes.customerView}?tillId=${Uri.encodeQueryComponent(tillId)}',
  );
}

/// Profile → Customer display: pair customer-facing screens with tills.
class CustomerDisplayCard extends StatefulWidget {
  const CustomerDisplayCard({super.key});

  @override
  State<CustomerDisplayCard> createState() => _CustomerDisplayCardState();
}

class _CustomerDisplayCardState extends State<CustomerDisplayCard> {
  CustomerDisplay get _hub => CustomerDisplay.instance;

  String _targetTillId = '';
  CustomerDisplayFeed? _pairFeed;
  String _pairFeedTill = '';

  @override
  void initState() {
    super.initState();
    _targetTillId = TillService.instance.activeTill?.id ?? '';
  }

  @override
  void dispose() {
    _pairFeed?.dispose();
    super.dispose();
  }

  void _snack(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _snack('$what copied.');
  }

  Future<void> _openInNewTab(String tillId) async {
    final String? link = customerViewLink(tillId);
    if (link == null) return;
    final bool ok = await launchUrl(
      Uri.parse(link),
      webOnlyWindowName: '_blank',
    );
    if (!ok && mounted) _snack('The browser blocked the new tab.');
  }

  Future<void> _editWelcome() async {
    final TextEditingController ctrl = TextEditingController(
      text: _hub.settings.welcomeMessage,
    );
    final String? text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Welcome message'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 120,
          decoration: const InputDecoration(
            hintText: 'e.g. 10% off all drinks this week!',
            helperText: 'Shown on customer displays between sales.',
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (text == null) return;
    await _hub.saveSettings(
      _hub.settings.copyWith(welcomeMessage: text.trim()),
    );
    if (mounted) _snack('Welcome message saved.');
  }

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year} '
      '${d.hour.toString().padLeft(2, '0')}:'
      '${d.minute.toString().padLeft(2, '0')}';

  /// Removes a lost or offline display from this till without its code.
  Future<void> _forceUnpair(PairedDisplay d) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Force unpair this display?'),
        content: Text(
          '"${d.name.isEmpty ? 'Customer display' : d.name}" stops showing '
          'this till\'s sales. Use this for a display that is lost, broken or '
          'offline; it will need a new pairing code to show the till again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Force unpair'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await DisplayPairing.instance.forceUnpair(d);
    if (mounted) _snack('Display unpaired.');
  }

  /// A live status for this device's own pairing (when it is a display).
  CustomerDisplayFeed? _feedFor(String tillId) {
    if (tillId == _pairFeedTill) return _pairFeed;
    _pairFeed?.dispose();
    _pairFeedTill = tillId;
    _pairFeed = tillId.isEmpty ? null : (CustomerDisplayFeed(tillId)..start());
    return _pairFeed;
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    return SurfaceCard(
      child: AnimatedBuilder(
        animation: Listenable.merge([
          _hub.settingsChanged,
          TillService.instance.activeTillChanged,
          StoreProfileState.notifier,
          DisplayPairing.instance.displaysChanged,
        ]),
        builder: (context, _) {
          final CustomerDisplaySettings settings = _hub.settings;
          final List<Till> tills = TillService.instance.tills;
          final Till? active = TillService.instance.activeTill;
          if (CustomerDisplay.tillById(_targetTillId) == null) {
            _targetTillId = active?.id ?? (tills.isEmpty ? '' : tills.first.id);
          }
          final List<PairedDisplay> myDisplays = [
            for (final PairedDisplay d
                in DisplayPairing.instance.pairedDisplays)
              if (d.tillId == active?.id) d,
          ];
          final Till? paired = settings.isPaired
              ? CustomerDisplay.tillById(settings.pairedTillId)
              : null;
          final bool pairedMissing =
              settings.pairedTillId.isNotEmpty && paired == null;
          final CustomerDisplayFeed? feed = _feedFor(
            paired == null ? '' : paired.id,
          );
          final TextStyle small = TextStyle(fontSize: 12, color: p.textMuted);
          final TextStyle heading = TextStyle(
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.connected_tv_rounded, color: p.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Customer display / Till pairing',
                      style: heading,
                    ),
                  ),
                ],
              ),
              Text(
                'Show the customer their items and total on a second screen: '
                '${kIsWeb ? 'another browser tab or window (e.g. on a second '
                          'monitor), or ' : ''}a tablet or computer signed in '
                'to this store.',
                style: small,
              ),
              const SizedBox(height: 12),

              // This device as a till.
              Text('This device', style: heading),
              const SizedBox(height: 4),
              if (active == null)
                Text(
                  'Choose this device\'s till in Tills first.',
                  style: small.copyWith(color: p.warning),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Till "${active.name}" · code ${active.id}',
                        style: TextStyle(color: p.textPrimary),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy till code',
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      onPressed: () => _copy(active.id, 'Till code'),
                    ),
                  ],
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: settings.shareToOtherDevices && _hub.cloudAvailable,
                onChanged: _hub.cloudAvailable
                    ? (v) => _hub.saveSettings(
                        settings.copyWith(shareToOtherDevices: v),
                      )
                    : null,
                title: const Text('Share this till\'s cart with other devices'),
                subtitle: Text(
                  _hub.cloudAvailable
                      ? 'Sends the cart through your store database, for a '
                            'display on a tablet or another computer.'
                      : 'Needs a signed-in store with its store database '
                            '(not the demo). Tabs of this browser work '
                            'without it.',
                  style: small,
                ),
              ),
              // Displays paired with this till (each by a one-time code).
              if (active != null) ...[
                const SizedBox(height: 4),
                Text(
                  myDisplays.isEmpty
                      ? 'No customer displays paired with this till.'
                      : 'Paired displays',
                  style: myDisplays.isEmpty ? small : heading,
                ),
                for (final PairedDisplay d in myDisplays)
                  ListTile(
                    key: ValueKey('paired-display-${d.displayId}'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(Icons.tv_rounded, color: p.primary),
                    title: Text(d.name.isEmpty ? 'Customer display' : d.name),
                    subtitle: Text(
                      'Paired ${_date(d.pairedAt)} · ${d.displayId}',
                      style: small,
                    ),
                    trailing: TextButton(
                      onPressed: () => _forceUnpair(d),
                      child: const Text('Force unpair'),
                    ),
                  ),
              ],
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.campaign_outlined, color: p.primary),
                title: const Text('Welcome message'),
                subtitle: Text(
                  settings.welcomeMessage.isEmpty
                      ? 'None (optional): shown while no one is being served.'
                      : settings.welcomeMessage,
                  style: small,
                ),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: _editWelcome,
              ),

              // Open a display for a till.
              const SizedBox(height: 4),
              Text('Open a customer display', style: heading),
              const SizedBox(height: 6),
              if (tills.isEmpty)
                Text('This store has no tills yet.', style: small)
              else ...[
                DropdownButtonFormField<String>(
                  initialValue: _targetTillId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Till to show',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final Till t in tills)
                      DropdownMenuItem(
                        value: t.id,
                        child: Text(
                          '${t.name}${t.id == active?.id ? ' (this device)' : ''}',
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => _targetTillId = v ?? ''),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (kIsWeb)
                      FilledButton.icon(
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: const Text('Open in new tab'),
                        onPressed: () => _openInNewTab(_targetTillId),
                      ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.tv_rounded, size: 18),
                      label: const Text('Show on this device'),
                      onPressed: () => openCustomerView(context, _targetTillId),
                    ),
                    if (kIsWeb)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.link_rounded, size: 18),
                        label: const Text('Copy link'),
                        onPressed: () => _copy(
                          customerViewLink(_targetTillId)!,
                          'Customer View link',
                        ),
                      ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Copy pairing code'),
                      onPressed: () => _copy(_targetTillId, 'Pairing code'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'On the display device: sign in to this store, open '
                  'Profile → Customer display → Show on this device, and '
                  'pick the till or enter its pairing code. The till then '
                  'shows a one-time code to type on the display.',
                  style: small,
                ),
              ],

              // This device as a display.
              const SizedBox(height: 12),
              Text('This device as a display', style: heading),
              const SizedBox(height: 4),
              if (paired == null)
                Text(
                  pairedMissing
                      ? 'Paired with a till that no longer exists, or '
                            'without a code. Pair it again.'
                      : 'Not paired. Opening a customer display asks that '
                            'till for a pairing code.',
                  style: small.copyWith(
                    color: pairedMissing ? p.warning : p.textMuted,
                  ),
                )
              else
                AnimatedBuilder(
                  animation: Listenable.merge([feed!.status, feed.source]),
                  builder: (context, _) {
                    final (
                      String word,
                      Color color,
                    ) = switch (feed.status.value) {
                      DisplayLinkStatus.live => ('Live', p.success),
                      DisplayLinkStatus.waiting => (
                        'Waiting for till',
                        p.warning,
                      ),
                      DisplayLinkStatus.offline => ('Offline', p.danger),
                    };
                    return Row(
                      children: [
                        Icon(Icons.circle, size: 10, color: color),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Paired to "${paired.name}" · $word'
                            '${feed.source.value.isEmpty || word != 'Live' ? '' : ' (via ${feed.source.value})'}',
                            style: TextStyle(color: p.textPrimary),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              if (settings.pairedTillId.isNotEmpty)
                Wrap(
                  spacing: 8,
                  children: [
                    if (paired != null)
                      TextButton(
                        onPressed: () => openCustomerView(context, paired.id),
                        child: const Text('Open display'),
                      ),
                    TextButton(
                      onPressed: () async {
                        // A code-paired display needs the till's unpair
                        // code; a broken pairing is just forgotten.
                        final bool done = paired != null
                            ? await showUnpairDialog(context, paired.id)
                            : (await _hub.unpair().then((_) => true));
                        if (done && mounted) {
                          _snack('This device is no longer paired.');
                        }
                      },
                      child: const Text('Unpair'),
                    ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}
