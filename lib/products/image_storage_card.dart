import 'package:flutter/material.dart';
import 'package:shopkeeper/products/drive_images.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Profile → Image storage: how much of the store Google account's Drive
/// is still free, as a percentage (product photos are kept there).
///
/// It loads by itself when Drive access is already allowed on this device
/// in this run (after an upload, or silently on Android); otherwise a tap
/// asks Google once. Offline or failed: the last figure (if any) and Retry.
class ImageStorageCard extends StatefulWidget {
  const ImageStorageCard({super.key});

  /// The last figure fetched in this run, shown straight away next time.
  @visibleForTesting
  static DriveQuota? lastQuota;

  @override
  State<ImageStorageCard> createState() => _ImageStorageCardState();
}

enum _Status { idle, loading, ready, needsAccess, failed }

class _ImageStorageCardState extends State<ImageStorageCard> {
  _Status _status = _Status.idle;
  String _error = '';
  int _request = 0;

  @override
  void initState() {
    super.initState();
    ProductImages.quotaChanged.addListener(_refreshQuietly);
    if (ImageStorageCard.lastQuota != null) _status = _Status.ready;
    if (ProductImages.available) _load(interactive: false);
  }

  @override
  void dispose() {
    ProductImages.quotaChanged.removeListener(_refreshQuietly);
    super.dispose();
  }

  void _refreshQuietly() {
    if (ProductImages.available) _load(interactive: false);
  }

  Future<void> _load({required bool interactive}) async {
    final int request = ++_request;
    setState(() {
      if (ImageStorageCard.lastQuota == null || interactive) {
        _status = _Status.loading;
      }
    });
    try {
      final DriveQuota quota = await ProductImages.quota(
        interactive: interactive,
      );
      if (!mounted || request != _request) return;
      ImageStorageCard.lastQuota = quota;
      setState(() => _status = _Status.ready);
    } on DriveImageException catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        if (e.authExpired && !interactive) {
          if (ImageStorageCard.lastQuota == null) {
            _status = _Status.needsAccess;
          }
        } else {
          _status = _Status.failed;
          _error = e.message;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bool available = ProductImages.available;
    final DriveQuota? quota = ImageStorageCard.lastQuota;

    final String headline;
    final String detail;
    Widget? action;
    if (!available) {
      headline = 'Google Drive';
      detail = ProductImages.unavailableReason;
    } else if (_status == _Status.loading && quota == null) {
      headline = 'Checking Google Drive…';
      detail = 'Product photos are kept in your store\'s Google Drive.';
    } else if (_status == _Status.needsAccess) {
      headline = 'Google Drive';
      detail =
          'Allow Drive access once to see how much space is left for '
          'product photos.';
      action = FilledButton.tonal(
        key: const Key('image-storage-check'),
        onPressed: () => _load(interactive: true),
        child: const Text('Check Drive space'),
      );
    } else if (quota != null) {
      headline = quota.percentLabel;
      detail = [
        quota.detailLabel,
        if (quota.email.isNotEmpty) quota.email,
        if (_status == _Status.failed) 'Not refreshed: $_error',
      ].join(' · ');
      if (_status == _Status.failed) {
        action = TextButton(
          key: const Key('image-storage-retry'),
          onPressed: () => _load(interactive: true),
          child: const Text('Retry'),
        );
      }
    } else if (_status == _Status.failed) {
      headline = 'Google Drive not reached';
      detail = _error;
      action = TextButton(
        key: const Key('image-storage-retry'),
        onPressed: () => _load(interactive: true),
        child: const Text('Retry'),
      );
    } else {
      headline = 'Google Drive';
      detail = 'Product photos are kept in your store\'s Google Drive.';
    }

    final double? free = available ? quota?.freeFraction : null;
    final Color barColor = free == null
        ? p.primary
        : free <= 0.1
        ? p.danger
        : free <= 0.3
        ? p.warning
        : p.primary;

    return SurfaceCard(
      key: const Key('image-storage-card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.photo_library_outlined, color: p.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  headline,
                  key: const Key('image-storage-percent'),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: p.textPrimary,
                  ),
                ),
              ),
              if (_status == _Status.loading && quota != null)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (free != null || (_status == _Status.loading && available)) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                key: const Key('image-storage-bar'),
                // The bar shows space used, so it fills up as Drive does.
                value: free == null ? null : (1 - free).clamp(0.0, 1.0),
                minHeight: 10,
                backgroundColor: p.surfaceAlt,
                color: barColor,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            detail,
            key: const Key('image-storage-detail'),
            style: TextStyle(fontSize: 12, color: p.textMuted),
          ),
          if (action != null) ...[
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerLeft, child: action),
          ],
        ],
      ),
    );
  }
}
