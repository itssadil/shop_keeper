part of '../profile_screen.dart';

/// Storage: how full the store database is, and the way into the store
/// data manager; then how much Google Drive space is left for product
/// photos.
extension _ProfileStorage on _ProfileScreenState {
  Widget _buildStorageSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _sectionTitle(
        'Storage',
        subtitle: 'How much of the free store database your data uses.',
      ),
      const SizedBox(height: 10),
      const StorageUsageCard(),
      const SizedBox(height: 16),
      _sectionTitle(
        'Image storage',
        subtitle: 'Free space in the Google Drive that keeps product photos.',
      ),
      const SizedBox(height: 10),
      const ImageStorageCard(),
    ],
  );
}
