part of '../profile_screen.dart';

/// Storage: how full the store database is, and the way into the store
/// data manager.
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
    ],
  );
}
