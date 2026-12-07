// Vietos kortelė – tas pats turinys ir tekstai kaip svetainėje (web/src/main.ts showSpot):
// nuotrauka, kategorija, pavadinimas + ▲▼, autorius, Directions / Fly there / Share / Comment, istorija, koordinatės,
// fotografavimo laikas, šaltinis, „Report“, komentarai.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/local.dart';
import '../data/store.dart';
import '../format.dart';
import '../models.dart';
import 'chat.dart';
import 'photo.dart';
import 'widgets.dart';

class PlaceCard extends StatefulWidget {
  final Spot spot;
  final Store store;
  final ScrollController? scroll;
  final bool focusComments;
  final VoidCallback onClose, onFly, onDirections;
  const PlaceCard({super.key, required this.spot, required this.store, this.scroll, this.focusComments = false,
      required this.onClose, required this.onFly, required this.onDirections});
  @override
  State<PlaceCard> createState() => _PlaceCardState();
}

class _PlaceCardState extends State<PlaceCard> {
  final _commentsKey = GlobalKey(), _input = FocusNode();
  bool _more = false;
  Spot get s => widget.spot;

  @override
  void initState() {
    super.initState();
    widget.store.track('open', s.id);
    if (widget.focusComments) WidgetsBinding.instance.addPostFrameCallback((_) => Future.delayed(const Duration(milliseconds: 380), _toComments));
  }

  @override
  void dispose() { _input.dispose(); super.dispose(); }

  void _toComments({bool focus = false}) {
    final c = _commentsKey.currentContext;
    if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    if (focus) _input.requestFocus();
  }

  Future<void> _share() async {
    widget.store.track('share', s.id);
    await sharePlace(context, widget.store, s);
  }

  Future<void> _report() async {
    final ctl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: const Color(0xFF141A2C),
        title: const Text('Report this photo'),
        content: TextField(controller: ctl, autofocus: true, maxLines: 3,
            decoration: const InputDecoration(hintText: 'Why are you reporting this photo? (spam, wrong place, private property, inappropriate…)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('Report')),
        ],
      ),
    );
    if (reason == null || reason.isEmpty) return;
    await widget.store.report(s.id, reason).catchError((_) {});
    if (mounted) toast(context, 'Thanks – a moderator will review it');
  }

  @override
  Widget build(BuildContext context) {
    final c = catOf(s.category);
    final ratio = s.width > 0 && s.height > 0 ? s.height / s.width : 0.66;
    final story = s.description == null ? '' : tidy(s.description!);
    final src = (s.source ?? '').startsWith('https://') ? s.source! : '';
    return Stack(children: [
      ListView(controller: widget.scroll, padding: EdgeInsets.zero, children: [
        GestureDetector(
          onTap: () => openLightbox(context, s.photo.isNotEmpty ? s.photo : s.photoM, s.title),
          child: AspectRatio(
            aspectRatio: 1 / ratio.clamp(0.5, 1.25),
            child: Container(
              color: hexColor(s.color),
              child: Photo(s.photoM, placeholder: s.thumb),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, runSpacing: 6, children: [Tag('${c.icon} ${c.label}'), if (s.approx) const Tag('👁 Approx. location', dim: true)]),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(s.title, style: const TextStyle(fontSize: 25, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: -.3))),
              const SizedBox(width: 10),
              VoteWidget(spot: s, store: widget.store),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: Text.rich(TextSpan(style: const TextStyle(color: C.muted, fontSize: 14), children: [
                if ((s.author ?? '').isNotEmpty) ...[const TextSpan(text: 'by '), TextSpan(text: s.author, style: const TextStyle(color: C.txt, fontWeight: FontWeight.w700)), const TextSpan(text: ' · ')],
                TextSpan(text: fmtWhen(s.createdAt)),
              ]))),
              ListenableBuilder(listenable: local, builder: (context, _) {
                final on = local.isSaved(s.id);
                return IconButton(
                  tooltip: on ? 'Remove from Saved' : 'Save',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(on ? Icons.bookmark : Icons.bookmark_border, color: on ? C.acc : C.muted),
                  onPressed: () async {
                    final now = await local.toggleSave(s);
                    if (context.mounted) toast(context, now ? 'Saved – find it in Explore → Saved' : 'Removed from Saved');
                  },
                );
              }),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              if (!s.approx) _Act(icon: Icons.near_me_outlined, label: 'Directions', primary: true, onTap: widget.onDirections),
              _Act(icon: Icons.flight_outlined, label: 'Fly there', primary: s.approx, onTap: widget.onFly),
              _Act(icon: Icons.ios_share, label: 'Share', onTap: _share),
              _Act(icon: Icons.chat_bubble_outline, label: 'Comment', onTap: () => _toComments(focus: true)),
            ]),
            if (story.isNotEmpty) ...[
              const SizedBox(height: 18),
              const Text('Story & history', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.muted, letterSpacing: .4)),
              const SizedBox(height: 6),
              GestureDetector(
                onTap: () => setState(() => _more = true),
                child: Text(story, maxLines: _more ? null : 5, overflow: _more ? null : TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, height: 1.5, color: Color(0xFFD5DCEC))),
              ),
              if (!_more && story.length > 260)
                TextButton(onPressed: () => setState(() => _more = true), style: TextButton.styleFrom(padding: EdgeInsets.zero), child: const Text('Read more')),
            ],
            const SizedBox(height: 14),
            if (s.approx)
              const _Li(icon: Icons.visibility_outlined, small: 'Location', text: 'Approximate – the author keeps the exact spot secret')
            else
              _Li(icon: Icons.gps_fixed, small: 'Coordinates', text: fmtCoord(s.lat, s.lon), trailing: Icons.copy_rounded, onTap: () async {
                final t = '${s.lat.toStringAsFixed(5)}, ${s.lon.toStringAsFixed(5)}';
                await Clipboard.setData(ClipboardData(text: t));
                if (context.mounted) toast(context, 'Coordinates copied');
              }),
            if (s.takenAt != null) _Li(icon: Icons.schedule, small: 'Taken', text: '${fmtTaken(s.takenAt!, s.lon)}  local solar time'),
            if (src.isNotEmpty)
              _Li(icon: Icons.photo_camera_outlined, small: 'Photo source', text: sourceName(src), trailing: Icons.open_in_new,
                  onTap: () => launchUrl(Uri.parse(src), mode: LaunchMode.externalApplication)),
            _Li(icon: Icons.flag_outlined, text: 'Report this photo', warn: true, onTap: _report),
            const SizedBox(height: 8),
            CommentsSection(key: _commentsKey, spot: s, store: widget.store, focus: _input),
            SizedBox(height: MediaQuery.paddingOf(context).bottom + 24),
          ]),
        ),
      ]),
      Positioned(
        top: 12, right: 12,
        child: GestureDetector(
          onTap: widget.onClose,
          child: Container(width: 32, height: 32, alignment: Alignment.center,
              decoration: const BoxDecoration(color: Color(0x8C080B14), shape: BoxShape.circle),
              child: const Text('✕', style: TextStyle(fontSize: 14, color: Colors.white))),
        ),
      ),
    ]);
  }
}

class _Act extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final VoidCallback onTap;
  const _Act({required this.icon, required this.label, required this.onTap, this.primary = false});
  @override
  Widget build(BuildContext context) => Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Material(
            color: primary ? null : const Color(0x1AFFFFFF),
            borderRadius: BorderRadius.circular(14),
            child: Ink(
              decoration: primary ? BoxDecoration(gradient: C.fab, borderRadius: BorderRadius.circular(14)) : null,
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(children: [
                    Icon(icon, size: 22, color: primary ? const Color(0xFF1B1206) : C.txt),
                    const SizedBox(height: 4),
                    Text(label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: primary ? const Color(0xFF1B1206) : C.txt)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}

class _Li extends StatelessWidget {
  final IconData icon;
  final String? small;
  final String text;
  final IconData? trailing;
  final bool warn;
  final VoidCallback? onTap;
  const _Li({required this.icon, this.small, required this.text, this.trailing, this.warn = false, this.onTap});
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
          child: Row(children: [
            Icon(icon, size: 20, color: warn ? const Color(0xFFFF8A8A) : C.muted),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (small != null) Text(small!, style: const TextStyle(fontSize: 11.5, color: C.muted)),
                Text(text, style: TextStyle(fontSize: 14.5, color: warn ? const Color(0xFFFF8A8A) : C.txt)),
              ]),
            ),
            if (trailing != null) Icon(trailing, size: 18, color: C.muted),
          ]),
        ),
      );
}

class CommentsSection extends StatefulWidget {
  final Spot spot;
  final Store store;
  final FocusNode? focus;
  const CommentsSection({super.key, required this.spot, required this.store, this.focus});
  @override
  State<CommentsSection> createState() => _CommentsSectionState();
}

class _CommentsSectionState extends State<CommentsSection> {
  List<Comment>? _list;
  final _ctl = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.store.comments(widget.spot.id).then((l) { if (mounted) setState(() => _list = l); }, onError: (_) { if (mounted) setState(() => _list = []); });
  }

  Future<void> _post() async {
    final body = _ctl.text.trim();
    if (body.isEmpty || _busy) return;
    if (!await ensureName(context)) return;
    setState(() => _busy = true);
    try {
      final c = await widget.store.comment(widget.spot.id, body);
      _ctl.clear();
      widget.spot.commentsCount++;
      widget.store.track('comment', widget.spot.id);
      if (mounted) setState(() => _list = [...?_list, c]);
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 10),
      Row(children: [
        const Text('Comments', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(width: 8),
        if (l != null && l.isNotEmpty) Text('${l.length}', style: const TextStyle(color: C.muted, fontWeight: FontWeight.w600)),
      ]),
      const SizedBox(height: 8),
      if (l == null)
        const Padding(padding: EdgeInsets.all(12), child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
      else if (l.isEmpty)
        const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Be the first to share what you know about this place.', style: TextStyle(color: C.muted)))
      else
        for (final c in l)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text.rich(TextSpan(children: [
                  TextSpan(text: c.author, style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(text: '  ${ago(c.createdAt)}', style: const TextStyle(color: C.muted, fontSize: 12)),
                ]))),
                if (widget.store.online && !c.mine)
                  InkWell(
                    borderRadius: BorderRadius.circular(9),
                    onTap: () => messageCommentAuthor(context, widget.store, c),
                    child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        child: Text('Message', style: TextStyle(color: C.acc, fontSize: 12, fontWeight: FontWeight.w700))),
                  ),
              ]),
              const SizedBox(height: 2),
              Text(c.body, style: const TextStyle(height: 1.4)),
            ]),
          ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _ctl, focusNode: widget.focus, maxLength: 1000, textInputAction: TextInputAction.send, onSubmitted: (_) => _post(),
            decoration: InputDecoration(
              hintText: 'Add a comment, a tip or a memory…', counterText: '', isDense: true, filled: true, fillColor: const Color(0x14FFFFFF),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(99), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(onPressed: _busy ? null : _post, child: const Text('Post')),
      ]),
    ]);
  }
}

Future<void> sharePlace(BuildContext context, Store store, Spot s) async {
  final url = store.shareUrl(s);
  try {
    await SharePlus.instance.share(ShareParams(title: s.title, text: '${s.title}\n$url'));
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted) toast(context, 'Link copied');
  }
}

void openLightbox(BuildContext context, String url, String title) {
  Navigator.of(context).push(PageRouteBuilder(
    opaque: false,
    barrierColor: Colors.black,
    pageBuilder: (c, _, _) => Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        Positioned.fill(child: InteractiveViewer(maxScale: 6, child: Center(child: Photo(url, fit: BoxFit.contain)))),
        Positioned(
          top: MediaQuery.paddingOf(c).top + 8, right: 12,
          child: IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close, color: Colors.white), tooltip: 'Close'),
        ),
      ]),
    ),
  ));
}
