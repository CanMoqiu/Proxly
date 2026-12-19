import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

abstract final class DashboardButtonStyle {
  static const double minimumHeight = AppControlLayout.touchTarget;
  static const double spacing = AppControlLayout.inlineGap;
  static const double iconSize = AppControlLayout.compactIcon;
  static const double cornerRadius = 12;
  static const padding = EdgeInsets.symmetric(
      horizontal: AppControlLayout.inset, vertical: AppControlLayout.rowGap);

  static const action = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(48, minimumHeight)),
    padding: WidgetStatePropertyAll(padding),
    shape: WidgetStatePropertyAll(RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(cornerRadius)),
    )),
    textStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.padded,
  );

  static const icon = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size.square(minimumHeight)),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.padded,
  );
}
