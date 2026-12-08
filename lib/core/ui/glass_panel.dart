import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Frosted-glass surface: `ClipRRect` + `BackdropFilter` (blur 20×20) with a
/// subtle vertical sheen, hairline border and soft drop shadow.
///
/// Uses [BackdropFilter.grouped], so several panels inside one
/// [BackdropGroup] share a single backdrop read on Impeller.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(26)),
    this.padding = const EdgeInsets.all(16),
    this.blurSigma = 20,
    this.tint,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final double blurSigma;

  /// Optional colour wash blended over the glass (e.g. warm at golden hour).
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: const [
          BoxShadow(
            color: AppColors.glassShadow,
            blurRadius: 30,
            spreadRadius: -6,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter.grouped(
          filter: ui.ImageFilter.blur(
            sigmaX: blurSigma,
            sigmaY: blurSigma,
            tileMode: TileMode.mirror,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    (tint ?? Colors.transparent).withValues(alpha: 0.10),
                    AppColors.glassFillTop,
                  ),
                  AppColors.glassFillBottom,
                ],
              ),
              border: Border.all(color: AppColors.glassBorder, width: 0.8),
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Small pill-shaped glass button used for chips and toggles.
class GlassPill extends StatelessWidget {
  const GlassPill({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    this.highlighted = false,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final bool highlighted;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(999));
    return Semantics(
      button: onTap != null,
      label: semanticLabel,
      child: GlassPanel(
        borderRadius: radius,
        padding: EdgeInsets.zero,
        blurSigma: 20,
        tint: highlighted ? AppColors.sun : null,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}
