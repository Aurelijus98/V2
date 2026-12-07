import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'glass_panel.dart';

/// Shown instead of the globe when the build was made without a Mapbox
/// public access token, with the exact command that fixes it.
class MissingTokenScreen extends StatelessWidget {
  const MissingTokenScreen({super.key});

  static const String command =
      'flutter run --dart-define=MAPBOX_ACCESS_TOKEN=pk.…';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.oled,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: GlassPanel(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.key_rounded, color: AppColors.sun, size: 28),
                  const SizedBox(height: 14),
                  const Text(
                    'Trūksta Mapbox prieigos rakto',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Programa sukompiliuota be MAPBOX_ACCESS_TOKEN. '
                    'Paleiskite ją su viešuoju (pk.) raktu:',
                    style: TextStyle(
                      height: 1.4,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFF0C0F15),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.glassBorder),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: SelectableText(
                        command,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
