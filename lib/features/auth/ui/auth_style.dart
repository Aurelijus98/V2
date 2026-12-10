import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// Auth UI tokens: OLED black, zero-blur dark "glass", emerald accent.
abstract final class AuthStyle {
  static const Color emerald = Color(0xFF19B86B);
  static const Color emeraldSoft = Color(0x3319B86B);
  static const Color sheet = AppColors.neutral;
  static const Color field = AppColors.neutralField;
  static const Color error = Color(0xFFFF6B6B);

  static InputDecoration input(String label, {String? hint, Widget? suffix}) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        suffixIcon: suffix,
        filled: true,
        fillColor: field,
        labelStyle: const TextStyle(color: AppColors.textSecondary),
        hintStyle: const TextStyle(color: AppColors.textTertiary),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.glassBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: emerald, width: 1.4),
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      );
}

/// Full-width emerald (primary) or outlined (secondary) button.
class AuthButton extends StatelessWidget {
  const AuthButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = true,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget? icon;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final child = busy
        ? const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2.2),
          )
        : Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[icon!, const SizedBox(width: 10)],
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
            ],
          );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    const size = Size.fromHeight(50);
    const text = TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600);
    return primary
        ? FilledButton(
            onPressed: busy ? null : onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: AuthStyle.emerald,
              foregroundColor: Colors.black,
              disabledBackgroundColor: AuthStyle.emeraldSoft,
              minimumSize: size,
              shape: shape,
              textStyle: text,
            ),
            child: child,
          )
        : OutlinedButton(
            onPressed: busy ? null : onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.textPrimary,
              backgroundColor: const Color(0x0DFFFFFF),
              side: const BorderSide(color: AppColors.glassBorderStrong),
              minimumSize: size,
              shape: shape,
              textStyle: text,
            ),
            child: child,
          );
  }
}
