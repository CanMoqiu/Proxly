import 'package:flutter/material.dart';
import '../app_buttons.dart';
import '../adaptive_ui.dart';
import 'dashboard_button_style.dart';

class DashboardOperationButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool warning;
  final bool enabled;
  final VoidCallback onTap;

  const DashboardOperationButton({
    super.key,
    required this.label,
    required this.icon,
    this.warning = false,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppActionButton(
      variant: warning ? AppButtonVariant.caution : AppButtonVariant.primary,
      onPressed: enabled ? onTap : null,
      style: DashboardButtonStyle.action,
      icon: Icon(icon, size: DashboardButtonStyle.iconSize),
      child: AdaptiveSingleLineText(label),
    );
  }
}
