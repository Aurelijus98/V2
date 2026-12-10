import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../core/analytics/analytics.dart';
import '../../../core/async/latest_only_runner.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/app_icons.dart';
import '../../../core/ui/aurora_snack.dart';
import '../home/aurora_strings.dart';
import '../map/gps/my_location_button.dart';
import '../map/web/aurora_web.dart';
import '../places/place_menus.dart';
import '../timeline/timeline_controller.dart';
import 'photon_search.dart';
import 'search_pin.dart';

/// HTTP client for place search (overridable in tests).
final photonClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// Floating place search bar (Nominatim + ArcGIS + Photon fallback) with
/// dark obsidian glass styling, subtle VeroMaps emerald focus glow, voice
/// input, and a tightly anchored results dropdown in an [OverlayPortal].
class AuroraSearchBar extends ConsumerStatefulWidget {
  const AuroraSearchBar({
    super.key,
    this.dropUp = false,
    this.showLocation = true,
    this.showMenu = false,
    this.embedded = false,
    this.autofocus = false,
    this.focusTrigger,
    this.height = 44,
  });

  /// Results open above the bar (the phone's bottom search pill).
  final bool dropUp;

  /// My Location inside the bar, after the mic and a hairline (the phone
  /// pill and the sidebar search; the wide map keeps its own button too).
  final bool showLocation;

  /// The main menu button at the end of the bar.
  final bool showMenu;

  /// Inset style inside a sidebar panel: rounded-rect field with crisp 1 px
  /// border and no floating drop shadow (avoids clipped shadow corners).
  final bool embedded;

  /// Takes the keyboard focus when it appears (the sidebar's search icon).
  final bool autofocus;

  /// Takes the focus whenever this changes (the sidebar's rail search icon).
  final ValueListenable<int>? focusTrigger;

  final double height;

  @override
  ConsumerState<AuroraSearchBar> createState() => _AuroraSearchBarState();
}

class _AuroraSearchBarState extends ConsumerState<AuroraSearchBar>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const Duration _debounce = Duration(milliseconds: 240);
  static const Color _emerald = Color(0xFF19CC74);
  static const Color _emeraldBright = Color(0xFF6EE7B7);

  final TextEditingController _controller = TextEditingController();
  late final FocusNode _focus = FocusNode(
    onKeyEvent: (node, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        node.unfocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
  );
  final LayerLink _link = LayerLink();
  final OverlayPortalController _overlay = OverlayPortalController();
  final SpeechToText _speech = SpeechToText();
  final Object _tapGroup = Object();

  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  late final LatestOnlyRunner<String> _runner = LatestOnlyRunner<String>(
    _search,
    debugLabel: 'PlaceSearch',
  );

  Timer? _debounceTimer;
  List<PhotonResult> _results = const [];
  bool _loading = false;
  bool _failed = false;
  bool _speechReady = false;
  bool _listening = false;
  bool _pickFirstOnLoad = false;

  /// The on-screen keyboard was seen open while the field had focus.
  bool _keyboardSeen = false;
  void Function()? _cancelMapDown;
  void Function()? _cancelWebKeyboard;

  /// Bar width from the latest layout, applied strictly to the overlay card.
  double _barWidth = 340;

  final GlobalKey _barKey = GlobalKey();

  /// Room for the results above the bar (drop-up), from the last layout.
  double _roomAbove() {
    final box = _barKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return 340;
    final top = box.localToGlobal(Offset.zero).dy;
    final safeTop = MediaQuery.paddingOf(context).top;
    return math.max(120, top - safeTop - 24);
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    widget.focusTrigger?.addListener(_focusRequested);
    WidgetsBinding.instance.addObserver(this);
    // Web: the street map is an HTML element, outside Flutter's tap
    // regions, and Android's back key may close the keyboard without a
    // blur; both must still let go of the field.
    _cancelMapDown = listenMapPointerDown(_unfocus);
    _cancelWebKeyboard = listenWebKeyboardClosed(_unfocus);
  }

  void _focusRequested() => _focus.requestFocus();

  /// Lets go of the field (no cursor, no focus glow, keyboard down).
  void _unfocus() {
    if (!mounted || !_focus.hasFocus) return;
    _focus.unfocus();
  }

  /// The keyboard closed (Android back, its hide key): the field lets go
  /// too, so nothing has to be tapped to leave it.
  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final inset = views.first.viewInsets.bottom;
    if (!_focus.hasFocus) {
      _keyboardSeen = false;
      return;
    }
    if (inset > 0) {
      _keyboardSeen = true;
    } else if (_keyboardSeen) {
      _keyboardSeen = false;
      _unfocus();
    }
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (!_focus.hasFocus) _keyboardSeen = false;
    if (_focus.hasFocus) searchAnalytics.focus();
    setState(() {});
    _syncOverlay();
  }

  /// Opens/closes the anchored results dropdown from event handlers only.
  void _syncOverlay() {
    if (!mounted) return;
    final open = _focus.hasFocus && _controller.text.trim().length >= 2;
    if (open) {
      if (!_overlay.isShowing) _overlay.show();
    } else if (_overlay.isShowing) {
      _overlay.hide();
    }
  }

  void _setLoading(bool value) {
    _loading = value;
    if (value) {
      if (!_pulseController.isAnimating) _pulseController.repeat();
    } else if (_pulseController.isAnimating) {
      _pulseController.stop();
    }
  }

  @override
  void dispose() {
    widget.focusTrigger?.removeListener(_focusRequested);
    _debounceTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _cancelMapDown?.call();
    _cancelWebKeyboard?.call();
    _focus
      ..removeListener(_onFocusChanged)
      ..dispose();
    _pulseController.dispose();
    _runner.dispose();
    _controller.dispose();
    if (_speechReady) _speech.cancel();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounceTimer?.cancel();
    _pickFirstOnLoad = false;
    final query = text.trim();
    if (query.isEmpty) SearchPin.clear();
    if (query.length < 2) {
      setState(() {
        _results = const [];
        _setLoading(false);
        _failed = false;
      });
      _syncOverlay();
      return;
    }
    setState(() {
      _setLoading(true);
      _failed = false;
    });
    _syncOverlay();
    _debounceTimer = Timer(_debounce, () => _runner.submit(query));
  }

  void _onSubmitted(String text) {
    final query = text.trim();
    // Search submitted: the keyboard goes down and the field lets go.
    _focus.unfocus();
    if (query.length < 2) return;
    if (_results.isNotEmpty && !_loading) {
      _pick(_results.first);
      return;
    }
    _debounceTimer?.cancel();
    _pickFirstOnLoad = true;
    setState(() {
      _setLoading(true);
      _failed = false;
    });
    _syncOverlay();
    _runner.submit(query);
  }

  Future<void> _search(String query) async {
    try {
      final results = await PhotonSearch.search(
        query,
        client: ref.read(photonClientProvider),
      );
      if (!mounted || query != _controller.text.trim()) return;
      searchAnalytics.results(query, results.length);
      final autoPick = _pickFirstOnLoad && results.isNotEmpty;
      // Submitted with the field closed: say so when nothing was found (the
      // dropdown that would say it is closed).
      if (_pickFirstOnLoad && results.isEmpty && !_focus.hasFocus) {
        _snack(
          '${AuroraStrings.searchNoResults} for “$query”',
          icon: LucideIcons.searchX,
        );
      }
      _pickFirstOnLoad = false;
      setState(() {
        _results = results;
        _setLoading(false);
        _failed = false;
      });
      if (autoPick) {
        _pick(results.first);
      }
    } catch (_) {
      if (!mounted || query != _controller.text.trim()) return;
      if (_pickFirstOnLoad && !_focus.hasFocus) {
        _snack(AuroraStrings.searchError, icon: LucideIcons.wifiOff);
      }
      _pickFirstOnLoad = false;
      searchAnalytics.failed(query);
      setState(() {
        _results = const [];
        _setLoading(false);
        _failed = true;
      });
    }
  }

  void _pick(PhotonResult result) {
    searchAnalytics.select(result.name, _results.indexOf(result));
    _debounceTimer?.cancel();
    _pickFirstOnLoad = false;
    _controller.text = result.name;
    _controller.selection = TextSelection.collapsed(offset: result.name.length);
    _focus.unfocus();
    setState(() {
      _results = const [];
      _setLoading(false);
      _failed = false;
    });
    _syncOverlay();
    // The pin waits at the place, hidden, and drops in when the flight
    // lands; a newer search replaces it.
    final pin = SearchPin.show(result.point);
    final timeline = ref.read(timelineControllerProvider.notifier);
    // Release GPS Follow Mode before flying to a searched place so live GPS
    // ticks never yank the camera back or abort the flight.
    timeline.followUser(false);
    unawaited(
      timeline
          .flyTo(
            result.point,
            zoom: result.zoom,
            pitch: result.zoom >= 13 ? 56 : 30,
          )
          .then(
            (_) => SearchPin.land(pin),
            onError: (_) => SearchPin.land(pin),
          ),
    );
  }

  void _clear() {
    SearchPin.clear();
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

  void _snack(String message, {IconData icon = LucideIcons.info}) {
    if (!mounted) return;
    AuroraSnack.show(context, message, icon: icon);
  }

  @override
  Widget build(BuildContext context) {
    final query = _controller.text.trim();
    final focused = _focus.hasFocus;

    return OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: (context) {
        final card = _ResultsDropdownCard(
          results: _results,
          loading: _loading,
          failed: _failed,
          pulse: _pulseController,
          onPick: _pick,
          maxHeight: widget.dropUp ? math.min(340, _roomAbove()) : 340,
        );
        // Positioned gives loose height + exact _barWidth so the dropdown
        // never stretches across the full Overlay Stack or covers zoom pills.
        return Positioned(
          left: 0,
          top: 0,
          width: _barWidth,
          child: CompositedTransformFollower(
            link: _link,
            showWhenUnlinked: false,
            targetAnchor: widget.dropUp
                ? Alignment.topLeft
                : Alignment.bottomLeft,
            followerAnchor: widget.dropUp
                ? Alignment.bottomLeft
                : Alignment.topLeft,
            offset: Offset(0, widget.dropUp ? -8 : 8),
            child: TapRegion(
              groupId: _tapGroup,
              child: kIsWeb ? PointerInterceptor(child: card) : card,
            ),
          ),
        );
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth.isFinite && constraints.maxWidth > 0) {
            _barWidth = constraints.maxWidth;
          }
          final radius = widget.embedded ? 12.0 : widget.height / 2;
          final fillColor = widget.embedded
              ? (focused ? AppColors.neutralRaised : AppColors.neutralField)
              : AppColors.neutral;
          return CompositedTransformTarget(
            link: _link,
            child: AnimatedContainer(
              key: _barKey,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              height: widget.height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.all(Radius.circular(radius)),
                color: fillColor,
                border: Border.all(
                  color: focused
                      ? AppIcon.active.withValues(alpha: 0.58)
                      : (widget.embedded
                            ? const Color(0x16FFFFFF)
                            : const Color(0x20FFFFFF)),
                  width: 1,
                  strokeAlign: BorderSide.strokeAlignInside,
                ),
                // Inside a sidebar: zero outer shadow so nothing clips into
                // harsh corners. Floating over the map: clean neutral shadow.
                boxShadow: widget.embedded
                    ? const <BoxShadow>[]
                    : const <BoxShadow>[
                        BoxShadow(
                          color: Color(0x52000000),
                          blurRadius: 22,
                          offset: Offset(0, 8),
                        ),
                        BoxShadow(
                          color: Color(0x2E000000),
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.all(Radius.circular(radius)),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
                      child: Row(
                        children: [
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 160),
                            child: Icon(
                              LucideIcons.search,
                              key: ValueKey<bool>(focused),
                              size: AppIcon.small,
                              color: focused ? AppIcon.active : AppIcon.idle,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _controller,
                              focusNode: _focus,
                              autofocus: widget.autofocus,
                              groupId: _tapGroup,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w400,
                                color: AppColors.textPrimary,
                                letterSpacing: 0.1,
                              ),
                              cursorColor: _emerald,
                              cursorWidth: 1.5,
                              textInputAction: TextInputAction.search,
                              decoration: InputDecoration.collapsed(
                                hintText: AuroraStrings.searchHint,
                                hintStyle: const TextStyle(
                                  fontSize: 13.5,
                                  color: Color(0xB3AEB9C8),
                                ),
                              ),
                              onChanged: _onChanged,
                              onSubmitted: _onSubmitted,
                              onTapOutside: (_) => _focus.unfocus(),
                            ),
                          ),
                          if (query.isNotEmpty)
                            _BarIcon(
                              icon: LucideIcons.x,
                              tooltip: AuroraStrings.clearSearch,
                              onTap: _clear,
                            ),
                          _BarIcon(
                            icon: _listening
                                ? LucideIcons.audioLines
                                : LucideIcons.mic,
                            tooltip: _listening
                                ? AuroraStrings.voiceListening
                                : AuroraStrings.voiceInput,
                            color: _listening
                                ? const Color(0xFFFF6B6B)
                                : AppIcon.idle,
                            activeFill: _listening
                                ? const Color(0x2EFF5A5F)
                                : null,
                            onTap: _toggleVoice,
                          ),
                          if (widget.showLocation) ...[
                            Container(
                              key: const Key('pill-divider'),
                              width: 1,
                              height: 18,
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              color: const Color(0x22FFFFFF),
                            ),
                            const MyLocationButton(embedded: true),
                          ],
                          if (widget.showMenu)
                            // Menu: My Pins, My Spots, Notifications.
                            _BarIcon(
                              icon: LucideIcons.menu,
                              tooltip: 'Menu',
                              onTap: () {
                                _focus.unfocus();
                                showMainMenu(context, ref);
                              },
                            ),
                        ],
                      ),
                    ),
                    if (_loading)
                      Positioned(
                        left: 18,
                        right: 18,
                        bottom: 0,
                        height: 2,
                        child: _EmeraldLoadingRail(
                          animation: _pulseController,
                          primary: _emerald,
                          bright: _emeraldBright,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Thin VeroMaps emerald pulse line sliding across the bottom rim of the bar
/// while geocoding is in flight.
class _EmeraldLoadingRail extends StatelessWidget {
  const _EmeraldLoadingRail({
    required this.animation,
    required this.primary,
    required this.bright,
  });

  final Animation<double> animation;
  final Color primary;
  final Color bright;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = animation.value;
        final pos = (t * 2.4 - 1.2).clamp(-1.2, 1.2);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(pos - 0.55, 0),
              end: Alignment(pos + 0.55, 0),
              colors: [
                Colors.transparent,
                primary.withValues(alpha: 0.75),
                bright,
                primary.withValues(alpha: 0.75),
                Colors.transparent,
              ],
              stops: const [0.0, 0.28, 0.5, 0.72, 1.0],
            ),
          ),
        );
      },
    );
  }
}

IconData _iconForCategory(String category) => switch (category) {
  'place' => LucideIcons.building2,
  'highway' => LucideIcons.route,
  'building' => LucideIcons.house,
  'amenity' || 'shop' => LucideIcons.store,
  'tourism' => LucideIcons.camera,
  'leisure' => LucideIcons.trees,
  'natural' => LucideIcons.mountain,
  'boundary' => LucideIcons.globe,
  _ => LucideIcons.mapPin,
};

class _BarIcon extends StatefulWidget {
  const _BarIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color = AppIcon.idle,
    this.activeFill,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color color;
  final Color? activeFill;

  @override
  State<_BarIcon> createState() => _BarIconState();
}

class _BarIconState extends State<_BarIcon> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final bg =
        widget.activeFill ??
        (_hover ? const Color(0x1CFFFFFF) : Colors.transparent);
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!kIsWeb) HapticFeedback.selectionClick();
            widget.onTap();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(widget.icon, size: AppIcon.small, color: widget.color),
          ),
        ),
      ),
    );
  }
}

class _ResultsDropdownCard extends StatelessWidget {
  const _ResultsDropdownCard({
    required this.results,
    required this.loading,
    required this.failed,
    required this.pulse,
    required this.onPick,
    this.maxHeight = 340,
  });

  final double maxHeight;
  final List<PhotonResult> results;
  final bool loading;
  final bool failed;
  final Animation<double> pulse;
  final ValueChanged<PhotonResult> onPick;

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (failed) {
      body = const _HintRow(
        icon: LucideIcons.cloudOff,
        iconColor: Color(0xFFFF6B6B),
        text: AuroraStrings.searchError,
      );
    } else if (results.isEmpty && loading) {
      body = _SearchingPlaceholder(pulse: pulse);
    } else if (results.isEmpty) {
      body = const _HintRow(
        icon: LucideIcons.searchX,
        iconColor: Color(0x999BA8B8),
        text: AuroraStrings.searchNoResults,
      );
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < results.length; i++) ...[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: Color(0x10FFFFFF),
                ),
              ),
            _ResultRow(result: results[i], onTap: () => onPick(results[i])),
          ],
        ],
      );
    }

    return Material(
      color: Colors.transparent,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(Radius.circular(14)),
          color: AppColors.neutral,
          border: Border.all(
            color: const Color(0x1CFFFFFF),
            width: 1,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 24,
              offset: Offset(0, 12),
            ),
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 6,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: const BorderRadius.all(Radius.circular(14)),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}

class _ResultRow extends StatefulWidget {
  const _ResultRow({required this.result, required this.onTap});

  final PhotonResult result;
  final VoidCallback onTap;

  @override
  State<_ResultRow> createState() => _ResultRowState();
}

class _ResultRowState extends State<_ResultRow> {
  static const Color _emerald = Color(0xFF19CC74);
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (!kIsWeb) HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.all(Radius.circular(10)),
            color: _hover ? AppColors.neutralRaised : Colors.transparent,
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF262624),
                  border: Border.all(
                    color: _hover
                        ? AppIcon.active.withValues(alpha: 0.45)
                        : const Color(0x16FFFFFF),
                    width: 1,
                    strokeAlign: BorderSide.strokeAlignInside,
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(
                  _iconForCategory(r.category),
                  size: 15,
                  color: _hover ? AppIcon.active : const Color(0xFFD2D2D0),
                ),
              ),
              const SizedBox(width: 11),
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
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                        height: 1.2,
                      ),
                    ),
                    if (r.secondary.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        r.secondary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xA6B8C4D4),
                          height: 1.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                LucideIcons.arrowUpRight,
                size: 14,
                color: _hover ? _emerald : const Color(0x669BA8B8),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchingPlaceholder extends StatelessWidget {
  const _SearchingPlaceholder({required this.pulse});

  final Animation<double> pulse;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pulse,
      builder: (context, _) {
        final wave = 0.5 + 0.5 * (1 - (pulse.value * 2 - 1).abs());
        final skelAlpha = (0.06 + 0.06 * wave).clamp(0.0, 1.0);
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF19CC74)
                          .withValues(alpha: 0.55 + 0.45 * wave),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF19E67A)
                              .withValues(alpha: 0.45 * wave),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 9),
                  const Text(
                    AuroraStrings.searchSearching,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Color(0xB8C5D0DE),
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (final w in const <double>[0.68, 0.48]) ...[
                Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: skelAlpha),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FractionallySizedBox(
                            widthFactor: w,
                            child: Container(
                              height: 10,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(5),
                                color: Colors.white.withValues(
                                  alpha: skelAlpha * 1.3,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          FractionallySizedBox(
                            widthFactor: w * 0.65,
                            child: Container(
                              height: 8,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(4),
                                color: Colors.white.withValues(
                                  alpha: skelAlpha,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _HintRow extends StatelessWidget {
  const _HintRow({
    required this.icon,
    required this.iconColor,
    required this.text,
  });

  final IconData icon;
  final Color iconColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(icon, size: 16, color: iconColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 12.5, color: Color(0xC0C5D0DE)),
            ),
          ),
        ],
      ),
    );
  }
}
