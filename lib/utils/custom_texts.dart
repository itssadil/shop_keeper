import 'package:flutter/material.dart';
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

  static final String storeName = "Nuraiza's tiny Toes";
  static final String storeNamePrefix = "NT";
  static final String storeAddress = "14 High Street, Bristol";
  static final String storePhoneNumber = "0117 496 0123";
  static final String storeVatNo = "GB123456789";
  static final String returnedDateBeforeDays = "15";

}
