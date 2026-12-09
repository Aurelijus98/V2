import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../../core/async/latest_only_runner.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/surface_panel.dart';
import '../home/aurora_strings.dart';
import '../timeline/timeline_controller.dart';
import 'photon_search.dart';

/// HTTP client for Photon (overridable in tests).
final photonClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// Floating place search on Photon (by Komoot): debounced autocomplete with
/// a dark glass results card, voice input (Web Speech API / Android / iOS)
/// and a fly-to on pick. The results hang in an [OverlayPortal] so opening
/// them never shifts the map's centered insets.
class AuroraSearchBar extends ConsumerStatefulWidget {
  const AuroraSearchBar({super.key});

  @override
  ConsumerState<AuroraSearchBar> createState() => _AuroraSearchBarState();
}

class _AuroraSearchBarState extends ConsumerState<AuroraSearchBar> {
  static const Duration _debounce = Duration(milliseconds: 300);

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  final LayerLink _link = LayerLink();
  final OverlayPortalController _overlay = OverlayPortalController();
  final SpeechToText _speech = SpeechToText();

  late final LatestOnlyRunner<String> _runner = LatestOnlyRunner<String>(
    _search,
    debugLabel: 'PhotonSearch',
  );

  Timer? _debounceTimer;
  List<PhotonResult> _results = const [];
  bool _loading = false;
  bool _failed = false;
  bool _speechReady = false;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _runner.dispose();
    _controller.dispose();
    _focus.dispose();
    if (_speechReady) _speech.cancel();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounceTimer?.cancel();
    final query = text.trim();
    if (query.length < 2) {
      setState(() {
        _results = const [];
        _loading = false;
        _failed = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _failed = false;
    });
    _debounceTimer = Timer(_debounce, () => _runner.submit(query));
  }

  Future<void> _search(String query) async {
    try {
      final results = await PhotonSearch.query(
        query,
        client: ref.read(photonClientProvider),
      );
      if (!mounted || query != _controller.text.trim()) return;
      setState(() {
        _results = results;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || query != _controller.text.trim()) return;
      setState(() {
        _results = const [];
        _loading = false;
        _failed = true;
      });
    }
  }

  void _pick(PhotonResult result) {
    _controller.text = result.name;
    _controller.selection = TextSelection.collapsed(
      offset: result.name.length,
    );
    _focus.unfocus();
    setState(() {
      _results = const [];
      _loading = false;
    });
    ref
        .read(timelineControllerProvider.notifier)
        .flyTo(
          result.point,
          zoom: result.zoom,
          pitch: result.zoom >= 13 ? 56 : 30,
        );
  }

  void _clear() {
    _controller.clear();
    _onChanged('');
    _focus.requestFocus();
  }

  Future<void> _toggleVoice() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    if (!_speechReady) {
      try {
        _speechReady = await _speech.initialize(
          onError: (_) {
            if (mounted) setState(() => _listening = false);
          },
          onStatus: (status) {
            if ((status == 'done' || status == 'notListening') && mounted) {
              setState(() => _listening = false);
            }
          },
        );
      } catch (_) {
        _speechReady = false;
      }
      if (!_speechReady) {
        _snack(AuroraStrings.voiceUnavailable);
        return;
      }
    }
    _focus.requestFocus();
    setState(() => _listening = true);
    try {
      await _speech.listen(
        onResult: (result) {
          _controller.text = result.recognizedWords;
          _controller.selection = TextSelection.collapsed(
            offset: _controller.text.length,
          );
          _onChanged(result.recognizedWords);
          if (result.finalResult && mounted) {
            setState(() => _listening = false);
          }
        },
        listenOptions: SpeechListenOptions(
          localeId: 'en_US',
          partialResults: true,
          cancelOnError: true,
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _listening = false);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xF01B212C),
        behavior: SnackBarBehavior.floating,
        width: 320,
      ),
    );
  }

  /// Bar width from the last layout, for the follower card.
  double _barWidth = 320;

  @override
  Widget build(BuildContext context) {
    final query = _controller.text.trim();
    final open = _focus.hasFocus && query.length >= 2;
    // show/hide must run in the build phase, never inside LayoutBuilder.
    // hide() on a detached controller (first build) asserts, so guard it.
    if (open) {
      _overlay.show();
    } else if (_overlay.isShowing) {
      _overlay.hide();
    }

    return OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: (context) {
        final card = _ResultsCard(
          results: _results,
          loading: _loading,
          failed: _failed,
          onPick: _pick,
        );
        return CompositedTransformFollower(
          link: _link,
          targetAnchor: Alignment.bottomLeft,
          followerAnchor: Alignment.topLeft,
          offset: const Offset(0, 6),
          child: SizedBox(
            width: _barWidth,
            child: kIsWeb ? PointerInterceptor(child: card) : card,
          ),
        );
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          _barWidth = constraints.maxWidth;
          return CompositedTransformTarget(
            link: _link,
            child: SurfacePanel(
              borderRadius: const BorderRadius.all(Radius.circular(22)),
              padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
              child: Row(
                children: [
                  const Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _focus,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: AppColors.textPrimary,
                      ),
                      cursorColor: AppColors.sun,
                      cursorWidth: 1.4,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration.collapsed(
                        hintText: AuroraStrings.searchHint,
                        hintStyle: const TextStyle(
                          fontSize: 13.5,
                          color: AppColors.textTertiary,
                        ),
                      ),
                      onChanged: _onChanged,
                      onSubmitted: (_) {
                        if (_results.isNotEmpty) _pick(_results.first);
                      },
                      onTapOutside: (_) =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                    ),
                  ),
                  if (query.isNotEmpty)
                    _BarIcon(
                      icon: Icons.close_rounded,
                      tooltip: AuroraStrings.clearSearch,
                      onTap: _clear,
                    ),
                  _BarIcon(
                    icon: Icons.mic_rounded,
                    tooltip: _listening
                        ? AuroraStrings.voiceListening
                        : AuroraStrings.voiceInput,
                    color: _listening
                        ? const Color(0xFFFF6B6B)
                        : AppColors.textSecondary,
                    onTap: _toggleVoice,
                  ),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.4,
                          color: AppColors.sun,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

IconData _iconForCategory(String category) => switch (category) {
  'place' => Icons.location_city_rounded,
  'highway' => Icons.route_rounded,
  'building' => Icons.home_rounded,
  'amenity' || 'shop' => Icons.storefront_rounded,
  'tourism' => Icons.photo_camera_rounded,
  'leisure' => Icons.park_rounded,
  'natural' => Icons.terrain_rounded,
  'boundary' => Icons.map_rounded,
  _ => Icons.place_rounded,
};

class _BarIcon extends StatelessWidget {
  const _BarIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color = AppColors.textSecondary,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }
}

class _ResultsCard extends StatelessWidget {
  const _ResultsCard({
    required this.results,
    required this.loading,
    required this.failed,
    required this.onPick,
  });

  final List<PhotonResult> results;
  final bool loading;
  final bool failed;
  final ValueChanged<PhotonResult> onPick;

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (failed) {
      body = const _HintRow(
        icon: Icons.cloud_off_rounded,
        text: AuroraStrings.searchError,
      );
    } else if (results.isEmpty) {
      body = _HintRow(
        icon: loading ? Icons.travel_explore_rounded : Icons.search_off_rounded,
        text: loading
            ? AuroraStrings.searchSearching
            : AuroraStrings.searchNoResults,
      );
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final r in results)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => onPick(r),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(
                      _iconForCategory(r.category),
                      size: 16,
                      color: AppColors.sun,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            r.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          if (r.secondary.isNotEmpty) ...[
                            const SizedBox(height: 1),
                            Text(
                              r.secondary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(
                      Icons.north_east_rounded,
                      size: 12,
                      color: AppColors.textTertiary,
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }

    return SurfacePanel(
      borderRadius: const BorderRadius.all(Radius.circular(18)),
      padding: const EdgeInsets.all(6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 330),
        child: SingleChildScrollView(child: body),
      ),
    );
  }
}

class _HintRow extends StatelessWidget {
  const _HintRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 15, color: AppColors.textTertiary),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}