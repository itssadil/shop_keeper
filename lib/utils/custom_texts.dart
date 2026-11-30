import 'package:flutter/material.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';

class CustomTexts {
  static Widget titleText({required String title, bool isLightColor = true, double? fontSize}) {
    return Builder(
      builder: (context) {
        final p = context.pal;
        return Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: fontSize,
            color: isLightColor ? p.textMuted : p.primary,
          ),
        );
      },
    );
  }

  static Widget subTitleText({required String title, Color? color}) {
    return Builder(
      builder: (context) {
        return Text(
          title,
          style: TextStyle(
            fontSize: 10,
            color: color ?? context.pal.textMuted,
          ),
        );
      },
    );
  }

  // Store details come from the saved store profile (see StoreProfileState),
  // so receipts, headers and the profile page all show what the owner set up.
  static String get storeName => StoreProfileState.current.name;
  static String get storeNamePrefix => StoreProfileState.current.receiptPrefix;
  static String get storeAddress => StoreProfileState.current.address;
  static String get storePhoneNumber => StoreProfileState.current.phone;
  static String get storeVatNo => StoreProfileState.current.vatNumber;
  static String get returnedDateBeforeDays =>
      StoreProfileState.current.returnDays.toString();
}
