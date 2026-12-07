// Explore: For You (srautas) · Groups (oficialios grupės pagal kategorijas) · Saved (išsaugotos vietos).
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../data/local.dart';
import '../data/store.dart';
import '../format.dart';
import '../models.dart';
import 'feed.dart';
import 'photo.dart';
import 'widgets.dart';

class ExploreScreen extends StatefulWidget {
  final Store store;
  final void Function(Spot s) onMap;
  final void Function(Spot s, bool comments) onOpen;
  final void Function(String channel) onChat;
  const ExploreScreen({super.key, required this.store, required this.onMap, required this.onOpen, required this.onChat});
  @override
  State<ExploreScreen> createState() => ExploreScreenState();
}

class ExploreScreenState extends State<ExploreScreen> {
  int _tab = 0;
  final _started = <int>{0};

  /// 0 – For You, 1 – Groups, 2 – Saved
  void show(int i) => setState(() { _tab = i; _started.add(i); });

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      color: C.bg,
      child: Stack(children: [
        for (final i in _started)
          Positioned.fill(child: Offstage(offstage: _tab != i, child: TickerMode(enabled: _tab == i, child: switch (i) {
            0 => FeedScreen(store: widget.store, onMap: widget.onMap, onOpen: widget.onOpen),
            1 => GroupsList(store: widget.store, onOpen: widget.onOpen, onChat: widget.onChat),
            _ => SavedList(store: widget.store, onOpen: widget.onOpen),
          }))),
        Positioned(
          top: top + 12, left: 0, right: 0,
          child: Center(child: Glass(
            padding: const EdgeInsets.all(3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final (i, l) in ['For You', 'Groups', 'Saved'].indexed)
                GestureDetector(
                  onTap: () => setState(() { _tab = i; _started.add(i); }),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(color: _tab == i ? const Color(0xF2EEF2FB) : Colors.transparent, borderRadius: BorderRadius.circular(99)),
                    child: Text(l, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _tab == i ? const Color(0xFF111522) : C.muted)),
                  ),
                ),
            ]),
          )),
        ),
      ]),
    );
  }
}

// ================= Groups =================
class GroupsList extends StatefulWidget {
  final Store store;
  final void Function(Spot s, bool comments) onOpen;
  final void Function(String channel) onChat;
  const GroupsList({super.key, required this.store, required this.onOpen, required this.onChat});
  @override
  State<GroupsList> createState() => _GroupsListState();
}

class _GroupsListState extends State<GroupsList> {
  Map<String, int> _counts = {};
  final _covers = <String, Spot>{};

  @override
  void initState() {
    super.initState();
    widget.store.categoryCounts().then((m) { if (mounted) setState(() => _counts = m); }).catchError((_) {});
    for (final g in groups) {
      widget.store.feed(sort: Sort.top, category: g.category, limit: 1).then((p) {
        if (mounted && p.items.isNotEmpty) setState(() => _covers[g.category] = p.items.first);
      }).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context), wide = MediaQuery.sizeOf(context).width >= 760;
    final cards = [for (final g in groups) _GroupCard(group: g, count: _counts.isEmpty ? null : _counts[g.category] ?? 0, cover: _covers[g.category], onTap: () => _open(g))];
    return ListView(
      padding: EdgeInsets.fromLTRB(16, pad.top + 70, 16, pad.bottom + 16),
      children: [
        Row(children: [
          const Text('Official groups', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(width: 8),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: const Color(0x1FFFFFFF), borderRadius: BorderRadius.circular(99)),
              child: Text('${groups.length}', style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 4),
        const Text('Places sorted by theme, each with its own chat.', style: TextStyle(color: C.muted)),
        const SizedBox(height: 14),
        if (wide)
          Wrap(spacing: 14, runSpacing: 14, children: [for (final c in cards) SizedBox(width: (MediaQuery.sizeOf(context).width - 46) / 2, child: c)])
        else
          for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 14), child: c),
      ],
    );
  }

  void _open(Group g) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupPage(
        group: g, store: widget.store, count: _counts.isEmpty ? null : _counts[g.category] ?? 0, cover: _covers[g.category],
        onOpen: (s) { Navigator.pop(context); widget.onOpen(s, false); },
        onChat: () { Navigator.pop(context); widget.onChat(g.channel); },
      )));
}

class _GroupCard extends StatelessWidget {
  final Group group;
  final int? count;
  final Spot? cover;
  final VoidCallback onTap;
  const _GroupCard({required this.group, required this.count, required this.cover, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final col = Color(catColors[group.category] ?? 0xFF9AA7C4);
    return Material(
      color: const Color(0xFF111626),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            height: 130, width: double.infinity,
            child: Stack(fit: StackFit.expand, children: [
              Container(decoration: BoxDecoration(gradient: LinearGradient(colors: [col.withValues(alpha: .55), const Color(0xFF111626)]))),
              if (cover != null) Photo(cover!.photoM, placeholder: cover!.thumb),
              const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0xAA000000)]))),
              Positioned(left: 12, top: 12, child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: const Color(0xCC0E1220), borderRadius: BorderRadius.circular(99)),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.verified, size: 14, color: C.acc), SizedBox(width: 4),
                  Text('Official', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
              )),
              Positioned(right: 12, bottom: 10, child: Text(group.cat.icon, style: const TextStyle(fontSize: 30))),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 14),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: col, shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Text(group.cat.label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ]),
                const SizedBox(height: 4),
                Text(group.blurb, style: const TextStyle(color: C.muted, height: 1.3)),
                const SizedBox(height: 8),
                Row(children: [
                  const Icon(Icons.place_outlined, size: 15, color: C.muted), const SizedBox(width: 3),
                  Text(count == null ? '…' : '${fmtNum(count!)} places', style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  const Icon(Icons.forum_outlined, size: 15, color: C.muted), const SizedBox(width: 3),
                  Text(group.tag, style: const TextStyle(color: C.muted)),
                ]),
              ])),
              const Icon(Icons.chevron_right, color: C.muted),
            ]),
          ),
        ]),
      ),
    );
  }
}

class GroupPage extends StatefulWidget {
  final Group group;
  final Store store;
  final int? count;
  final Spot? cover;
  final void Function(Spot s) onOpen;
  final VoidCallback onChat;
  const GroupPage({super.key, required this.group, required this.store, this.count, this.cover, required this.onOpen, required this.onChat});
  @override
  State<GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends State<GroupPage> {
  Sort _sort = Sort.top;
  final _items = <Spot>[];
  String? _next = '';
  bool _busy = false;
  int _gen = 0;

  @override
  void initState() { super.initState(); _more(); }

  Future<void> _more() async {
    if (_busy || _next == null) return;
    _busy = true;
    final my = _gen;
    try {
      final p = await widget.store.feed(sort: _sort, category: widget.group.category, cursor: _next!.isEmpty ? null : _next, limit: 24);
      if (my != _gen || !mounted) return;
      setState(() { _items.addAll(p.items); _next = p.next; });
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      _busy = false;
    }
  }

  void _setSort(Sort s) { if (s == _sort) return; setState(() { _sort = s; _items.clear(); _next = ''; _gen++; _busy = false; }); _more(); }

  @override
  Widget build(BuildContext context) {
    final g = widget.group, col = Color(catColors[g.category] ?? 0xFF9AA7C4);
    final cols = (MediaQuery.sizeOf(context).width / 160).floor().clamp(3, 8);
    return Scaffold(
      backgroundColor: C.bg,
      body: NotificationListener<ScrollNotification>(
        onNotification: (n) { if (n.metrics.extentAfter < 600) _more(); return false; },
        child: CustomScrollView(slivers: [
          SliverAppBar(
            pinned: true, expandedHeight: 220, backgroundColor: const Color(0xFF0E1220),
            flexibleSpace: FlexibleSpaceBar(
              title: Text('${g.cat.icon} ${g.cat.label}', style: const TextStyle(fontWeight: FontWeight.w800)),
              background: Stack(fit: StackFit.expand, children: [
                Container(color: col.withValues(alpha: .4)),
                if (widget.cover != null) Photo(widget.cover!.photoM, placeholder: widget.cover!.thumb),
                const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x55000000), Color(0x00000000), Color(0xDD03050B)]))),
              ]),
            ),
          ),
          SliverToBoxAdapter(child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.verified, size: 16, color: C.acc), const SizedBox(width: 4),
                const Text('Official group', style: TextStyle(fontWeight: FontWeight.w700)),
                const Spacer(),
                if (widget.count != null) Text('${fmtNum(widget.count!)} places', style: const TextStyle(color: C.muted)),
              ]),
              const SizedBox(height: 8),
              Text(g.blurb, style: const TextStyle(fontSize: 15, height: 1.4)),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: widget.onChat, icon: const Icon(Icons.forum_outlined), label: Text('Open ${g.tag} chat')),
              const SizedBox(height: 12),
              Wrap(spacing: 8, children: [
                for (final s in [Sort.top, Sort.hot, Sort.newest]) ChipButton(s.label, on: _sort == s, onTap: () => _setSort(s)),
              ]),
            ]),
          )),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 30),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 4, crossAxisSpacing: 4),
              itemCount: _items.length,
              itemBuilder: (_, i) {
                final s = _items[i];
                return GestureDetector(
                  onTap: () => widget.onOpen(s),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(fit: StackFit.expand, children: [
                      Container(color: hexColor(s.color), child: Photo(s.thumb)),
                      Positioned(left: 6, bottom: 5, right: 6, child: Text('▲ ${fmtNum(s.score)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 6, color: Colors.black)]))),
                    ]),
                  ),
                );
              },
            ),
          ),
          if (_next != null) const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))),
          if (_next == null && _items.isEmpty)
            const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(30), child: Text('No places in this group yet.\nBe the first – tap ＋ on the map.',
                textAlign: TextAlign.center, style: TextStyle(color: C.muted, height: 1.4)))),
        ]),
      ),
    );
  }
}

// ================= Saved =================
class SavedList extends StatelessWidget {
  final Store store;
  final void Function(Spot s, bool comments) onOpen;
  const SavedList({super.key, required this.store, required this.onOpen});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: local,
        builder: (context, _) {
          final pad = MediaQuery.paddingOf(context), list = local.saved(apiBase.isEmpty ? mapBase : apiRoot);
          if (list.isEmpty) {
            return const Center(child: Padding(padding: EdgeInsets.all(30), child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.bookmark_border, size: 46, color: C.muted),
              SizedBox(height: 10),
              Text('No saved places yet', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              SizedBox(height: 6),
              Text('Tap 🔖 on a place to keep it here – it works offline too.', textAlign: TextAlign.center, style: TextStyle(color: C.muted)),
            ])));
          }
          return ListView.separated(
            padding: EdgeInsets.fromLTRB(12, pad.top + 70, 12, pad.bottom + 16),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) {
              final s = list[i], c = catOf(s.category);
              return Material(
                color: const Color(0xFF111626),
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onOpen(s, false),
                  child: Row(children: [
                    SizedBox(width: 92, height: 80, child: Container(color: hexColor(s.color), child: Photo(s.thumb))),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text('${c.icon} ${c.label}${(s.author ?? '').isNotEmpty ? ' · ${s.author}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.muted)),
                    ])),
                    IconButton(tooltip: 'Remove', icon: const Icon(Icons.bookmark, color: C.acc), onPressed: () => local.toggleSave(s)),
                  ]),
                ),
              );
            },
          );
        },
      );
}
