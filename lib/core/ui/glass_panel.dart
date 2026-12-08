import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'surface_panel.dart';

export 'surface_panel.dart';

/// Zero-blur dark panel kept under the `GlassPanel` name for compatibility.
/// `blurSigma` is accepted and intentionally ignored to preserve 60–120 FPS
/// over MapLibre Native.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(22)),
    this.padding = const EdgeInsets.all(16),
    this.blurSigma = 0,
    this.backgroundColor = AppColors.panelFill,
    this.tint,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final double blurSigma;
  final Color backgroundColor;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    return SurfacePanel(
      borderRadius: borderRadius,
      padding: padding,
      backgroundColor: backgroundColor,
      tint: tint,
      child: child,
    );
  }
}

/// Zero-blur dark pill kept under the `GlassPill` name for compatibility.
class GlassPill extends StatelessWidget {
  const GlassPill({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    this.highlighted = false,
    this.accentColor = AppColors.sun,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final bool highlighted;
  final Color accentColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return SurfacePill(
      onTap: onTap,
      padding: padding,
      highlighted: highlighted,
      accentColor: accentColor,
      semanticLabel: semanticLabel,
      child: child,
    );
  }
}
