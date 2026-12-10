import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/layout.dart';

/// First-launch analytics choice. Small card at the bottom, dark like the rest
/// of the UI. [onDecision] gets true for Allow and false for Decline.
class ConsentCard extends StatefulWidget {
  const ConsentCard({super.key, required this.onDecision, this.onShown});

  final void Function(bool allow) onDecision;

  /// Called once when the card is on screen (to time the decision).
  final VoidCallback? onShown;

  /// Semantics labels of the two buttons; the tap tracker ignores them.
  static const Set<String> semanticsLabels = {
    'Allow analytics',
    'Decline analytics',
  };

  @override
  State<ConsentCard> createState() => _ConsentCardState();
}

class _ConsentCardState extends State<ConsentCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  )..forward();

  @override
  void initState() {
    super.initState();
    SidebarPin.pinned.addListener(_relayout);
    DrawerOpen.count.addListener(_relayout);
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onShown?.call());
  }

  void _relayout() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    SidebarPin.pinned.removeListener(_relayout);
    DrawerOpen.count.removeListener(_relayout);
    _c.dispose();
    super.dispose();
  }

  Widget _button(String label, String semantics, bool allow) {
    final filled = allow;
    return Semantics(
      button: true,
      label: semantics,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onDecision(allow),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: filled ? AppColors.sun : const Color(0x00000000),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: filled ? AppColors.sun : AppColors.glassBorderStrong,
            ),
          ),
          child: ExcludeSemantics(
            child: Text(
              label,
              style: TextStyle(
                color: filled ? const Color(0xFF141006) : AppColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (DrawerOpen.any) return const SizedBox.shrink();
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    Widget card = Container(
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: AppColors.sheetFill,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.glassBorder),
        boxShadow: const [
          BoxShadow(color: AppColors.glassShadow, blurRadius: 24),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Help improve VeroMaps',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Allow anonymous usage statistics: what you tap, search and '
            'which device you use. No name, no ads, no exact location.',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _button('Decline', 'Decline analytics', false),
              const SizedBox(width: 10),
              _button('Allow', 'Allow analytics', true),
            ],
          ),
        ],
      ),
    );
    if (kIsWeb) card = PointerInterceptor(child: card);
    // Phones: at the top, under the menu button, so it never covers the
    // search pill, its results (which open upward) or the bottom sheets.
    // Wide: in the map area (right of the sidebar), above the LIVE chip.
    final wide = AppLayout.isWide(context);
    final top = MediaQuery.viewPaddingOf(context).top;
    return Positioned(
      left: wide ? SidebarPin.reserved + 14 : 14,
      right: wide ? 66 : 14,
      top: wide ? null : top + 62,
      bottom: wide ? bottom + 58 : null,
      child: Align(
        alignment: wide ? Alignment.bottomCenter : Alignment.topCenter,
        child: FadeTransition(
          opacity: CurvedAnimation(parent: _c, curve: Curves.easeOut),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.12),
              end: Offset.zero,
            ).animate(CurvedAnimation(parent: _c, curve: Curves.easeOutCubic)),
            child: Material(type: MaterialType.transparency, child: card),
          ),
        ),
      ),
    );
  }
}
