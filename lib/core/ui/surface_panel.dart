import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// High-FPS semi-transparent dark surface without `BackdropFilter`.
///
/// Avoiding blur readbacks over MapLibre Native keeps mobile rendering locked
/// at 60–120 FPS while preserving crisp daytime contrast over bright imagery.
class SurfacePanel extends StatelessWidget {
  const SurfacePanel({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(22)),
    this.padding = const EdgeInsets.all(14),
    this.backgroundColor = AppColors.panelFill,
    this.borderColor = AppColors.glassBorder,
    this.tint,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final Color backgroundColor;
  final Color borderColor;

  /// Optional subtle accent wash blended onto the top border / fill.
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final fill = tint == null
        ? backgroundColor
        : Color.alphaBlend(tint!.withValues(alpha: 0.08), backgroundColor);
    final edge = tint == null
        ? borderColor
        : Color.alphaBlend(tint!.withValues(alpha: 0.22), borderColor);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: borderRadius,
        border: Border.all(
          color: edge,
          width: 1,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
        boxShadow: const [
          BoxShadow(
            color: AppColors.glassShadow,
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Compact pill-shaped dark control button (zero blur).
class SurfacePill extends StatelessWidget {
  const SurfacePill({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.highlighted = false,
    this.accentColor = AppColors.sun,
    this.backgroundColor = AppColors.pillFill,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final bool highlighted;
  final Color accentColor;
  final Color backgroundColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(999));
    final fill = highlighted
        ? Color.alphaBlend(
            accentColor.withValues(alpha: 0.20),
            AppColors.pillActiveFill,
          )
        : backgroundColor;
    final border = highlighted
        ? accentColor.withValues(alpha: 0.65)
        : AppColors.glassBorder;

    return Semantics(
      button: onTap != null,
      selected: highlighted,
      label: semanticLabel,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: radius,
          border: Border.all(
            color: border,
            width: 1,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
        ),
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
