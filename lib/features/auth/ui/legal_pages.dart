import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import 'auth_style.dart';

/// Short, honest Terms and Privacy pages (based on the original VeroMaps policy).
class LegalPage extends StatelessWidget {
  const LegalPage._(this.title, this.sections);

  factory LegalPage.terms() => const LegalPage._('Terms of Use', _terms);
  factory LegalPage.privacy() => const LegalPage._('Privacy Policy', _privacy);

  final String title;
  final List<(String, String)> sections;

  static Future<void> open(BuildContext context, LegalPage page) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => page, fullscreenDialog: true),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.oled,
      appBar: AppBar(
        backgroundColor: AppColors.oled,
        foregroundColor: AppColors.textPrimary,
        title: Text(title),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            const Text(
              'Last updated: 10 December 2026',
              style: TextStyle(color: AppColors.textTertiary, fontSize: 13),
            ),
            for (final (heading, body) in sections) ...[
              const SizedBox(height: 20),
              Text(
                heading,
                style: const TextStyle(
                  color: AuthStyle.emerald,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                body,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 14.5,
                  height: 1.45,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

const _who =
    'VeroMaps is a personal project run by Aurelijus Sankauskas (Roosendaal, '
    'the Netherlands). There is no registered company yet. Contact: '
    'info@veromaps.com.';

const List<(String, String)> _terms = [
  ('Who we are', _who),
  (
    'Age',
    'You must be at least 16 years old to create an account. Browsing the map '
        'as a guest needs no account.',
  ),
  (
    'Using VeroMaps',
    'VeroMaps helps you discover and share hidden places. Map data, opening '
        'hours and access can change, so always check on the spot. Do not '
        'trespass, respect residents and private property, and obey traffic '
        'rules. Never use the app in a way that distracts you while driving or '
        'cycling.',
  ),
  (
    'Your account and content',
    'Keep your sign-in details safe. You own what you post. By posting '
        'publicly you let VeroMaps show it in the app. Do not post unlawful, '
        'abusive or misleading content; accounts that do may be suspended.',
  ),
  (
    'No warranty',
    'VeroMaps is provided "as is", without guarantees. To the extent the law '
        'allows, we are not liable for indirect damage from using the app.',
  ),
  (
    'Changes',
    'We may update these terms as VeroMaps grows. If the change matters, we '
        'will ask you to agree again.',
  ),
];

const List<(String, String)> _privacy = [
  ('Who we are', _who),
  (
    'Account data',
    'When you create an account we store your e-mail address, date of birth '
        '(to check you are 16 or older), when you accepted these terms and '
        'which version, and optionally a username and profile picture. '
        'Passwords are stored only as a secure hash. If you sign in with '
        'Google, we receive your e-mail address and profile picture from '
        'Google.',
  ),
  (
    'Usage statistics',
    'Only if you allow analytics, the app sends anonymous usage events (for '
        'example searches, places opened, buttons used, device model and city-'
        'level location) so we can see what works and fix what does not. No '
        'exact GPS position is stored for statistics.',
  ),
  (
    'Where data is stored',
    'Account data is stored in Google Cloud in London, United Kingdom (the '
        'UK has an EU adequacy decision, so GDPR-level protection applies). '
        'Usage statistics are stored in Google Cloud in the Netherlands (EU). '
        'We do not sell personal data and share it only with '
        'the services needed to run the app (hosting, e-mail delivery, and '
        'Google if you use Google sign-in).',
  ),
  (
    'Location',
    'Your location is used on your device for the My Location button and is '
        'not stored on our servers.',
  ),
  (
    'Your rights',
    'You can ask for a copy of your data or for your account to be deleted at '
        'info@veromaps.com. Under the GDPR you may also complain to your data '
        'protection authority.',
  ),
  (
    'Children',
    'VeroMaps accounts are not for children under 16, and we do not knowingly '
        'collect their data.',
  ),
];
