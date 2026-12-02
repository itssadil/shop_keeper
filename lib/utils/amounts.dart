import 'package:shopkeeper/services/store_profile.dart';

class Amounts {
  /// Tax rate as a fraction (0.075 = 7.5%), set in the store profile.
  static double get defaultTax => StoreProfileState.current.taxRate;

  /// Product prices include the tax (store setting, on by default).
  static bool get taxIncluded => StoreProfileState.current.taxIncluded;
}
