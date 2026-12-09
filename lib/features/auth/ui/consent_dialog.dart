import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import 'auth_style.dart';
import 'legal_pages.dart';

/// "Agree to the Terms and Privacy Policy?" with Cancel / Agree.
Future<bool?> showConsentDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    barrierColor: const Color(0xB3000000),
    builder: (context) => AlertDialog(
      backgroundColor: const Color(0xFF0E1217),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: AppColors.glassBorder),
      ),
      title: const Text(
        'Terms and Privacy',
        style: TextStyle(color: AppColors.textPrimary, fontSize: 19),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'To create an account or sign in, please agree to the VeroMaps '
            'Terms of Use and Privacy Policy. You must be 16 or older.',
            style: TextStyle(color: AppColors.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            children: [
              TextButton(
                onPressed: () => LegalPage.open(context, LegalPage.terms()),
                child: const Text(
                  'Read Terms',
                  style: TextStyle(color: AuthStyle.emerald),
                ),
              ),
              TextButton(
                onPressed: () => LegalPage.open(context, LegalPage.privacy()),
                child: const Text(
                  'Read Privacy',
                  style: TextStyle(color: AuthStyle.emerald),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('consent-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text(
            'Cancel',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
        FilledButton(
          key: const Key('consent-agree'),
          onPressed: () => Navigator.of(context).pop(true),
          style: FilledButton.styleFrom(
            backgroundColor: AuthStyle.emerald,
            foregroundColor: Colors.black,
          ),
          child: const Text('Agree'),
        ),
      ],
    ),
  );
}
