import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/custom_colors.dart';

class CustomTexts {
  static Widget titleText({required String title, bool isLightColor = true, double? fontSize}) {
    return Text(
      title,
      style: TextStyle(
        fontWeight: FontWeight.bold,
        fontSize: fontSize,
        color: isLightColor
            ? CustomColors.primaryColor.withValues(alpha: 0.7)
            : CustomColors.primaryColor,
      ),
    );
  }

  static Widget subTitleText({required String title, Color? color}) {
    final Color effectiveColor = color ?? CustomColors.primaryColor.withValues(alpha: 0.7);
    return Text(
      title,
      style: TextStyle(
        fontSize: 10,
        color: effectiveColor,
      ),
    );
  }


  static final String storeName = "Nuraiza's tiny Toes";
  static final String storeNamePrefix = "NT";
  static final String storeAddress = "14 High Street, Bristol";
  static final String storePhoneNumber = "0117 496 0123";
  static final String storeVatNo = "GB123456789";
  static final String returnedDateBeforeDays = "15";

}
