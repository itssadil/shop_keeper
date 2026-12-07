part of '../profile_screen.dart';

/// The gradient header: store name, today's sales and stock stats.
extension _ProfileHeader on _ProfileScreenState {
  // ---------------------------------------------------------------------------
  // Header
  // ---------------------------------------------------------------------------

  Widget _headerStat({
    required IconData icon,
    required String label,
    required Widget value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: Colors.white70),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: value,
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    final Color top = context.pal.heroTop;
    final Color bottom = context.pal.heroBottom;
    const TextStyle statValue = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.bold,
      color: Colors.white,
    );

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: _primary.withValues(alpha: 0.28),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(right: -36, top: -36, child: _decorCircle(130)),
          Positioned(left: -28, bottom: -50, child: _decorCircle(110)),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.18),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.55),
                          width: 1.5,
                        ),
                      ),
                      // The store logo (the owner's own or their Google
                      // photo); the shop prefix when there is none.
                      child: ValueListenableBuilder<StoreProfile>(
                        valueListenable: StoreProfileState.notifier,
                        builder: (context, _, _) => StoreLogo.current(
                          key: const ValueKey('profile-store-logo'),
                          size: 55,
                          fallbackText: CustomTexts.storeNamePrefix,
                          background: Colors.transparent,
                          foreground: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            CustomTexts.storeName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.point_of_sale,
                                  size: 13,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 5),
                                // Shrinks with an ellipsis on narrow phones.
                                Flexible(
                                  child: Text(
                                    'Point of Sale Register',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _headerStat(
                        icon: Icons.payments_outlined,
                        label: "Today's sales",
                        value: const TodaysSalesValueText(style: statValue),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _headerStat(
                        icon: Icons.receipt_long_outlined,
                        label: 'Receipts today',
                        value: ValueListenableBuilder<List>(
                          valueListenable: History.historyNotifier,
                          builder: (context, sales, _) => Text(
                            '${_receiptsToday(sales)}',
                            style: statValue,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _headerStat(
                        icon: Icons.inventory_2_outlined,
                        label: 'Low stock',
                        value: Text('$_lowStockCount', style: statValue),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
