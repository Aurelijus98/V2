import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/glass_controls.dart';
import '../state/auth_controller.dart';
import 'auth_style.dart';

/// Small round account button for the map HUD. Guests get the sign-in sheet
/// (via [requireAuth]); signed-in users get a tiny account menu (sign out).
class AccountButton extends ConsumerWidget {
  const AccountButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(authControllerProvider);
    final signedIn = state is AuthAuthenticated;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        GlassCircleButton(
          key: const Key('account-button'),
          icon: signedIn ? LucideIcons.user : LucideIcons.user,
          tooltip: signedIn ? 'Account' : 'Sign in',
          size: 42,
          onTap: () => open(context, ref),
        ),
        if (signedIn)
          const Positioned(
            right: 2,
            top: 2,
            child: IgnorePointer(
              child: SizedBox(
                width: 10,
                height: 10,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AuthStyle.emerald,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// The account action wherever it sits (sidebar, nav bar, this button):
  /// guests get the sign-in sheet, signed-in users their account sheet.
  static Future<void> open(BuildContext context, WidgetRef ref) => requireAuth(
    context,
    () => _showAccount(context, ref),
    reason: 'Save places, add spots and join groups.',
  );

  static void _showAccount(BuildContext context, WidgetRef ref) {
    final state = ref.read(authControllerProvider);
    if (state is! AuthAuthenticated) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AuthStyle.sheet,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Signed in as',
                style: TextStyle(color: AppColors.textTertiary, fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                state.identity.email,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 18),
              AuthButton(
                key: const Key('account-signout'),
                label: 'Sign out',
                primary: false,
                onPressed: () {
                  ref.read(authControllerProvider.notifier).logout();
                  Navigator.of(context).pop();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
