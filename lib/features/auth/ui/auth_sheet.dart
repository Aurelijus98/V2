import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../../core/theme/app_theme.dart';
import '../auth_config.dart';
import '../data/age.dart';
import '../data/auth_models.dart';
import '../data/auth_service.dart';
import '../platform/google_id_token.dart';
import '../state/auth_controller.dart';
import 'auth_style.dart';
import 'consent_dialog.dart';
import 'dob_wheel_picker.dart';
import 'legal_pages.dart';

/// Opens the sign-in sheet. Resolves true when the user is signed in.
Future<bool> showAuthSheet(BuildContext context, String reason) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x99000000),
    builder: (context) {
      final sheet = AuthSheet(reason: reason);
      // Web: keep clicks from falling through to the MapLibre canvas.
      return kIsWeb ? PointerInterceptor(child: sheet) : sheet;
    },
  );
  return result ?? false;
}

/// Wires [requireAuth] to the real sheet. Add to the root ProviderScope.
final authSheetOverride = authSheetPresenterProvider.overrideWithValue(
  showAuthSheet,
);

enum _Step { checking, unavailable, methods, password, profile, code }

enum _ProfileFor { codeSignUp, passwordSignUp, google }

class AuthSheet extends ConsumerStatefulWidget {
  const AuthSheet({super.key, required this.reason, this.clock = DateTime.now});

  final String reason;
  final DateTime Function() clock;

  @override
  ConsumerState<AuthSheet> createState() => _AuthSheetState();
}

class _AuthSheetState extends ConsumerState<AuthSheet> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();

  _Step _step = _Step.checking;
  bool _termsAccepted = false;
  DateTime? _termsAcceptedAt;
  bool _busy = false;
  String? _error;
  String? _info;
  bool _obscure = true;

  // Sign-up profile step.
  _ProfileFor _profileFor = _ProfileFor.codeSignUp;
  late DateTime _birthdate = DateTime(widget.clock().year - 25, 1, 1);
  SignUpProfile? _profile;

  // Pending flows.
  AuthCodeSent? _codeFlow;
  GoogleIdToken? _google;
  String? _googleFlowId;

  AuthService? get _service => ref.read(authServiceProvider);

  @override
  void initState() {
    super.initState();
    _checkServer();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _checkServer() async {
    final service = _service;
    final ok = service != null && await service.isReachable();
    if (!mounted) return;
    setState(() => _step = ok ? _Step.methods : _Step.unavailable);
  }

  // ------------------------------------------------------------- helpers

  void _go(_Step step) => setState(() {
    _step = step;
    _error = null;
    _info = null;
  });

  Future<bool> _consent() => ensureConsent(
    accepted: _termsAccepted,
    askUser: () => showConsentDialog(context),
    markAccepted: () => setState(() {
      _termsAccepted = true;
      _termsAcceptedAt = widget.clock();
    }),
  );

  bool _validEmail() {
    final e = _email.text.trim();
    final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e);
    if (!ok) setState(() => _error = 'Enter a valid e-mail address.');
    return ok;
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await action();
    } on AuthUnavailableException {
      if (mounted) setState(() => _step = _Step.unavailable);
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Something went wrong. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _done(AuthSignedIn result) async {
    await ref.read(authControllerProvider.notifier).completeSignIn(result);
    if (mounted) Navigator.of(context).pop(true);
  }

  SignUpProfile _buildProfile() => SignUpProfile(
    birthdate: formatBirthdate(_birthdate),
    termsAcceptedAt: _termsAcceptedAt ?? widget.clock(),
    termsVersion: AuthConfig.termsVersion,
  );

  void _askProfile(_ProfileFor purpose) {
    _profileFor = purpose;
    _go(_Step.profile);
  }

  void _showCodeStep() {
    _code.clear();
    _go(_Step.code);
    setState(() => _info = 'We sent a 6-digit code to ${_email.text.trim()}.');
  }

  // ------------------------------------------------------------- actions

  Future<void> _onGoogle() async {
    if (!await _consent()) return;
    await _run(() async {
      final token = await ref.read(googleIdTokenSourceProvider).signIn();
      if (token == null) return; // Cancelled.
      final step = await _service!.signInWithGoogle(token.idToken, token.nonce);
      if (step is AuthSignedIn) return _done(step);
      if (step is AuthNeedsProfile) {
        _google = token;
        _googleFlowId = step.flowId;
        _askProfile(_ProfileFor.google);
      }
    });
  }

  Future<void> _onEmailCode() async {
    if (!_validEmail() || !await _consent()) return;
    await _run(() async {
      try {
        _codeFlow = await _service!.requestLoginCode(_email.text);
        _showCodeStep();
      } on AuthException catch (e) {
        if (!e.accountDoesNotExist) rethrow;
        _askProfile(_ProfileFor.codeSignUp); // New here: sign up.
      }
    });
  }

  Future<void> _onPasswordSignIn() async {
    if (!_validEmail()) return;
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter your password.');
      return;
    }
    if (!await _consent()) return;
    await _run(() async {
      await _done(
        await _service!.loginWithPassword(_email.text, _password.text),
      );
    });
  }

  Future<void> _onPasswordSignUp() async {
    if (!_validEmail()) return;
    if (_password.text.length < 8) {
      setState(() => _error = 'Use at least 8 characters for the password.');
      return;
    }
    if (!await _consent()) return;
    _askProfile(_ProfileFor.passwordSignUp);
  }

  Future<void> _onProfileContinue() async {
    final today = widget.clock();
    if (!isOldEnough(_birthdate, today, minimumAge: AuthConfig.minimumAge)) {
      setState(
        () => _error =
            'Sorry, you need to be at least ${AuthConfig.minimumAge} to create a '
            'VeroMaps account. You can still explore the map as a guest.',
      );
      return;
    }
    if (!await _consent()) return;
    final profile = _profile = _buildProfile();
    await _run(() async {
      switch (_profileFor) {
        case _ProfileFor.codeSignUp:
          _codeFlow = await _service!.requestRegistrationCode(
            _email.text,
            profile,
          );
          _showCodeStep();
        case _ProfileFor.passwordSignUp:
          await _done(
            await _service!.registerWithPassword(
              _email.text,
              _password.text,
              profile,
            ),
          );
        case _ProfileFor.google:
          final g = _google!;
          await _done(
            await _service!.completeGoogleSignUp(
              _googleFlowId!,
              g.idToken,
              g.nonce,
              profile,
            ),
          );
      }
    });
  }

  Future<void> _onSubmitCode() async {
    final code = _code.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = 'Enter the 6-digit code from the e-mail.');
      return;
    }
    final flow = _codeFlow!;
    await _run(() async {
      final result = flow.isRegistration
          ? await _service!.submitRegistrationCode(
              flow.flowId,
              _email.text,
              _profile!,
              code,
            )
          : await _service!.submitLoginCode(flow.flowId, _email.text, code);
      await _done(result);
    });
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Container(
            decoration: const BoxDecoration(
              color: AuthStyle.sheet,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              // Must be uniform: Flutter cannot paint a rounded non-uniform border.
              border: Border.fromBorderSide(
                BorderSide(color: AppColors.glassBorderStrong),
              ),
              boxShadow: [
                BoxShadow(
                  color: Color(0x6619B86B),
                  blurRadius: 40,
                  spreadRadius: -18,
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 16),
                          decoration: BoxDecoration(
                            color: const Color(0x33FFFFFF),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      ..._body(),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          key: const Key('auth-error'),
                          style: const TextStyle(
                            color: AuthStyle.error,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _title(String title, [String? subtitle]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w700,
        ),
      ),
      if (subtitle != null) ...[
        const SizedBox(height: 6),
        Text(
          subtitle,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 14,
            height: 1.35,
          ),
        ),
      ],
      const SizedBox(height: 18),
    ],
  );

  Widget _back(_Step to) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: _busy ? null : () => _go(to),
      icon: const Icon(LucideIcons.arrowLeft, size: 20),
      label: const Text('Back'),
      style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
    ),
  );

  List<Widget> _body() => switch (_step) {
    _Step.checking => [
      _title('VeroMaps account', widget.reason),
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: CircularProgressIndicator(color: AuthStyle.emerald),
        ),
      ),
    ],
    _Step.unavailable => [
      _title(
        'Sign-in is not available yet',
        kIsWeb && !AuthConfig.webSignIn
            ? 'Accounts work in the Android app first; the web version '
                  'cannot sign in yet. You can keep exploring the map as a '
                  'guest.'
            : 'Accounts are coming soon. We are still setting up the sign-in '
                  'server, so nothing was sent anywhere. You can keep '
                  'exploring the map as a guest.',
      ),
      AuthButton(
        key: const Key('auth-unavailable-ok'),
        label: 'Keep exploring',
        onPressed: () => Navigator.of(context).pop(false),
      ),
      const SizedBox(height: 8),
      AuthButton(
        label: 'Try again',
        primary: false,
        onPressed: () {
          _go(_Step.checking);
          _checkServer();
        },
      ),
    ],
    _Step.methods => _methods(),
    _Step.password => _passwordStep(),
    _Step.profile => _profileStep(),
    _Step.code => _codeStep(),
  };

  List<Widget> _methods() {
    final google = ref.read(googleIdTokenSourceProvider);
    return [
      _title('Sign in to VeroMaps', widget.reason),
      if (google.isAvailable) ...[
        AuthButton(
          key: const Key('auth-google'),
          label: 'Continue with Google',
          primary: false,
          icon: const _GoogleMark(),
          onPressed: _busy ? null : _onGoogle,
        ),
        const SizedBox(height: 16),
        const _OrDivider(),
        const SizedBox(height: 16),
      ],
      TextField(
        key: const Key('auth-email'),
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        style: const TextStyle(color: AppColors.textPrimary),
        decoration: AuthStyle.input('E-mail'),
        onSubmitted: (_) => _onEmailCode(),
      ),
      const SizedBox(height: 12),
      AuthButton(
        key: const Key('auth-email-code'),
        label: 'Continue with e-mail code',
        busy: _busy,
        onPressed: _onEmailCode,
      ),
      const SizedBox(height: 4),
      TextButton(
        key: const Key('auth-use-password'),
        onPressed: _busy ? null : () => _go(_Step.password),
        style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
        child: const Text('Use a password instead'),
      ),
      _termsRow(),
    ];
  }

  List<Widget> _passwordStep() => [
    _back(_Step.methods),
    _title('E-mail and password'),
    TextField(
      key: const Key('auth-email-pw'),
      controller: _email,
      keyboardType: TextInputType.emailAddress,
      autofillHints: const [AutofillHints.email],
      style: const TextStyle(color: AppColors.textPrimary),
      decoration: AuthStyle.input('E-mail'),
    ),
    const SizedBox(height: 12),
    TextField(
      key: const Key('auth-password'),
      controller: _password,
      obscureText: _obscure,
      autofillHints: const [AutofillHints.password],
      style: const TextStyle(color: AppColors.textPrimary),
      decoration: AuthStyle.input(
        'Password',
        suffix: IconButton(
          icon: Icon(
            _obscure ? LucideIcons.eye : LucideIcons.eyeOff,
            color: AppColors.textTertiary,
          ),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
      onSubmitted: (_) => _onPasswordSignIn(),
    ),
    const SizedBox(height: 14),
    AuthButton(
      key: const Key('auth-password-signin'),
      label: 'Sign in',
      busy: _busy,
      onPressed: _onPasswordSignIn,
    ),
    const SizedBox(height: 8),
    AuthButton(
      key: const Key('auth-password-signup'),
      label: 'Create account',
      primary: false,
      onPressed: _busy ? null : _onPasswordSignUp,
    ),
    _termsRow(),
  ];

  List<Widget> _profileStep() {
    final today = widget.clock();
    return [
      _back(
        _profileFor == _ProfileFor.passwordSignUp
            ? _Step.password
            : _Step.methods,
      ),
      _title(
        'Your date of birth',
        'VeroMaps accounts are for people aged ${AuthConfig.minimumAge}+. '
            'This is not shown to anyone.',
      ),
      DobWheelPicker(
        initial: _birthdate,
        today: today,
        onChanged: (d) => setState(() {
          _birthdate = d;
          _error = null;
        }),
      ),
      const SizedBox(height: 16),
      AuthButton(
        key: const Key('auth-profile-continue'),
        label: _profileFor == _ProfileFor.codeSignUp
            ? 'Send code'
            : 'Create account',
        busy: _busy,
        onPressed: _onProfileContinue,
      ),
      _termsRow(),
    ];
  }

  List<Widget> _codeStep() => [
    _back(_Step.methods),
    _title('Check your e-mail', _info),
    TextField(
      key: const Key('auth-code'),
      controller: _code,
      keyboardType: TextInputType.number,
      autofillHints: const [AutofillHints.oneTimeCode],
      maxLength: 6,
      textAlign: TextAlign.center,
      style: const TextStyle(
        color: AppColors.textPrimary,
        fontSize: 26,
        letterSpacing: 10,
        fontWeight: FontWeight.w600,
      ),
      decoration: AuthStyle.input('6-digit code').copyWith(counterText: ''),
      onSubmitted: (_) => _onSubmitCode(),
    ),
    const SizedBox(height: 14),
    AuthButton(
      key: const Key('auth-code-submit'),
      label: 'Continue',
      busy: _busy,
      onPressed: _onSubmitCode,
    ),
  ];

  Widget _termsRow() => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Row(
      children: [
        Checkbox(
          key: const Key('auth-terms'),
          value: _termsAccepted,
          activeColor: AuthStyle.emerald,
          checkColor: Colors.black,
          side: const BorderSide(color: AppColors.textTertiary, width: 1.4),
          onChanged: (v) => setState(() {
            _termsAccepted = v ?? false;
            _termsAcceptedAt = _termsAccepted ? widget.clock() : null;
          }),
        ),
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'I am 16+ and agree to the ',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              _link('Terms', () => LegalPage.open(context, LegalPage.terms())),
              const Text(
                ' and ',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              _link(
                'Privacy Policy',
                () => LegalPage.open(context, LegalPage.privacy()),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _link(String text, VoidCallback onTap) => InkWell(
    onTap: onTap,
    child: Text(
      text,
      style: const TextStyle(
        color: AuthStyle.emerald,
        fontSize: 13,
        decoration: TextDecoration.underline,
        decorationColor: AuthStyle.emerald,
      ),
    ),
  );
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();
  @override
  Widget build(BuildContext context) => const Row(
    children: [
      Expanded(child: Divider(color: AppColors.glassBorder)),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: Text(
          'or',
          style: TextStyle(color: AppColors.textTertiary, fontSize: 13),
        ),
      ),
      Expanded(child: Divider(color: AppColors.glassBorder)),
    ],
  );
}

/// Simple "G" mark (no bitmap asset needed).
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();
  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    alignment: Alignment.center,
    decoration: const BoxDecoration(
      color: Colors.white,
      shape: BoxShape.circle,
    ),
    child: const Text(
      'G',
      style: TextStyle(
        color: Color(0xFF4285F4),
        fontWeight: FontWeight.w800,
        fontSize: 14,
      ),
    ),
  );
}
