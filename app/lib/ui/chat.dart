// Chat: oficialūs miestų / temų kanalai, asmeninės žinutės, draugų grupės (mūsų Matrix serveris).
// Žinutės po vietomis lieka komentarais (vietos kortelėje) – atskirų grupių kiekvienai nuotraukai nėra.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/matrix.dart';
import '../data/store.dart';
import '../models.dart';
import 'widgets.dart';

String _time(int ts) {
  if (ts == 0) return '';
  final t = DateTime.fromMillisecondsSinceEpoch(ts), now = DateTime.now();
  final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return hm;
  return '${t.month}/${t.day} $hm';
}

class ChatScreen extends StatefulWidget {
  final Store store;
  const ChatScreen({super.key, required this.store});
  @override
  State<ChatScreen> createState() => ChatScreenState();
}

class ChatScreenState extends State<ChatScreen> {
  List<Map<String, dynamic>> _bundled = [];

  @override
  void initState() {
    super.initState();
    rootBundle.loadString('assets/chat-channels.json').then((t) {
      if (mounted) setState(() => _bundled = [for (final c in jsonDecode(t) as List) (c as Map).cast()]);
    });
    mx.start(widget.store);
  }

  /// Iš Explore → Groups „Open chat“
  Future<void> openChannel(String slug) async {
    await mx.start(widget.store);
    if (!mounted) return;
    if (mx.state != 'ready') { toast(context, mx.state == 'off' ? 'Chat needs the VeroMaps server' : 'Chat is not connected'); return; }
    final c = mx.channels.where((c) => c['slug'] == slug).firstOrNull;
    await _openChannel(c ?? {'slug': slug, 'alias': mx.alias(slug), 'name': slug});
  }

  Future<void> _openChannel(Map<String, dynamic> c) async {
    final alias = '${c['alias'] ?? mx.alias('${c['slug']}')}';
    var id = mx.rooms.values.where((r) => r.alias == alias).firstOrNull?.id;
    try {
      id ??= await mx.join(alias);
    } catch (e) {
      if (mounted) toast(context, '$e');
      return;
    }
    if (mounted) openRoom(context, id);
  }

  Future<void> _newGroup() async {
    final r = await Navigator.of(context).push<String>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const NewGroupPage()));
    if (r != null && mounted) openRoom(context, r);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Container(
      color: C.bg,
      child: ListenableBuilder(
        listenable: mx,
        builder: (context, _) {
          final ready = mx.state == 'ready';
          final chans = ready && mx.channels.isNotEmpty ? mx.channels : _bundled;
          final mine = ready ? (mx.rooms.values.where((r) => !mx.isChannel(r)).toList()..sort((a, b) => (b.last?.ts ?? 0).compareTo(a.last?.ts ?? 0))) : <Room>[];
          final joinedAliases = {for (final r in mx.rooms.values) r.alias};
          return ListView(padding: EdgeInsets.fromLTRB(12, pad.top + 14, 12, pad.bottom + 16), children: [
            Row(children: [
              const Padding(padding: EdgeInsets.only(left: 6), child: Text('Chat', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800))),
              const Spacer(),
              if (ready) IconButton(tooltip: 'New group', onPressed: _newGroup, icon: const Icon(Icons.group_add_outlined)),
            ]),
            if (mx.state == 'connecting') const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
            if (mx.state == 'off' || mx.state == 'error')
              Container(
                margin: const EdgeInsets.symmetric(vertical: 8),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: const Color(0x1FFFCF5A), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0x55FFCF5A))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(mx.state == 'off' ? 'Chat needs the VeroMaps server' : 'Chat is not connected',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: C.acc)),
                  const SizedBox(height: 4),
                  Text(mx.state == 'off'
                      ? 'This demo runs without a server, so you can look around the channels but not send messages.'
                      : mx.error, style: const TextStyle(color: C.muted)),
                  if (mx.state == 'error') TextButton(onPressed: () => mx.start(widget.store), child: const Text('Try again')),
                ]),
              ),
            if (mx.invites.isNotEmpty) ...[
              _head('Invitations'),
              for (final r in mx.invites.values)
                _tile(icon: r.direct ? '✉️' : '👥', title: mx.title(r), sub: '${mx.nameOf(r.id, r.inviter)} invited you', trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(tooltip: 'Decline', icon: const Icon(Icons.close), onPressed: () => mx.leave(r.id).catchError((_) {})),
                  IconButton(tooltip: 'Accept', icon: const Icon(Icons.check, color: C.acc), onPressed: () async {
                    try { final id = await mx.join(r.id); if (context.mounted) openRoom(context, id); } catch (e) { if (context.mounted) toast(context, '$e'); }
                  }),
                ])),
            ],
            if (ready) ...[
              _head('Messages'),
              if (mine.isEmpty)
                const Padding(padding: EdgeInsets.fromLTRB(8, 0, 8, 8), child: Text('Write to someone from a place’s comments (“Message”), or start a group with friends.', style: TextStyle(color: C.muted))),
              for (final r in mine)
                _tile(icon: r.direct ? '👤' : '👥', title: mx.title(r),
                    sub: r.last == null ? (r.direct ? 'Direct message' : 'Group') : '${r.last!.sender == mx.userId ? 'You' : mx.nameOf(r.id, r.last!.sender)}: ${r.last!.body}',
                    time: _time(r.last?.ts ?? 0), unread: r.unread, onTap: () => openRoom(context, r.id)),
            ],
            for (final kind in ['city', 'topic']) ...[
              _head(kind == 'city' ? 'Cities' : 'Topics'),
              for (final c in chans.where((c) => c['kind'] == kind))
                () {
                  final room = ready ? mx.rooms.values.where((r) => r.alias == c['alias']).firstOrNull : null;
                  return _tile(icon: '${c['icon'] ?? '#'}', title: '${c['name']}', sub: '${c['topic'] ?? ''}',
                      time: room?.last != null ? _time(room!.last!.ts) : '', unread: room?.unread ?? 0, joined: joinedAliases.contains(c['alias']),
                      onTap: () { if (ready) { _openChannel(c); } else { toast(context, 'Chat needs the VeroMaps server'); } });
                }(),
            ],
            const Padding(padding: EdgeInsets.all(16), child: Text('Comments about a place stay under the place itself.', textAlign: TextAlign.center, style: TextStyle(color: C.muted, fontSize: 12))),
          ]);
        },
      ),
    );
  }

  Widget _head(String t) => Padding(padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
      child: Text(t.toUpperCase(), style: const TextStyle(color: C.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .8)));

  Widget _tile({required String icon, required String title, required String sub, String time = '', int unread = 0, bool joined = false, Widget? trailing, VoidCallback? onTap}) =>
      Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(children: [
              Container(width: 46, height: 46, alignment: Alignment.center,
                  decoration: BoxDecoration(color: const Color(0x1AFFFFFF), borderRadius: BorderRadius.circular(14)), child: Text(icon, style: const TextStyle(fontSize: 21))),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                  if (joined) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.check_circle, size: 14, color: C.muted)),
                ]),
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.muted, fontSize: 13.5)),
              ])),
              ?trailing,
              if (trailing == null) Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(time, style: const TextStyle(color: C.muted, fontSize: 12)),
                const SizedBox(height: 4),
                if (unread > 0)
                  Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2), decoration: BoxDecoration(color: C.acc, borderRadius: BorderRadius.circular(99)),
                      child: Text('$unread', style: const TextStyle(color: Color(0xFF1B1206), fontSize: 12, fontWeight: FontWeight.w800))),
              ]),
            ]),
          ),
        ),
      );
}

void openRoom(BuildContext context, String id) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RoomPage(roomId: id)));

/// „Message“ prie komentaro: asmeninis pokalbis su komentaro autoriumi
Future<void> messageCommentAuthor(BuildContext context, Store store, Comment c) async {
  if (!store.online) { toast(context, 'Messages need the VeroMaps server'); return; }
  if (!await ensureName(context)) return;
  try {
    await mx.start(store);
    if (mx.state != 'ready') throw Exception(mx.error.isEmpty ? 'Chat is not available' : mx.error);
    final who = await store.chatContact(c.id);
    if (who == null) return;
    final id = await mx.dm(who.userId);
    if (context.mounted) openRoom(context, id);
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

class RoomPage extends StatefulWidget {
  final String roomId;
  const RoomPage({super.key, required this.roomId});
  @override
  State<RoomPage> createState() => _RoomPageState();
}

class _RoomPageState extends State<RoomPage> {
  final _ctl = TextEditingController();
  final _scroll = ScrollController();
  bool _loading = false, _sending = false;
  StreamSubscription? _sub;

  Room? get room => mx.rooms[widget.roomId];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() { if (_scroll.position.extentAfter < 300) _older(); });
    if ((room?.timeline.where((e) => e.isMessage).length ?? 0) < 20) _older();
    _sub = mx.events.listen((e) { if (e.$1 == widget.roomId) mx.markRead(widget.roomId); });
    mx.markRead(widget.roomId);
  }

  @override
  void dispose() { _sub?.cancel(); _ctl.dispose(); _scroll.dispose(); super.dispose(); }

  Future<void> _older() async {
    if (_loading || room == null || room!.atStart) return;
    _loading = true;
    try { await mx.older(widget.roomId); } catch (_) {} finally { _loading = false; }
  }

  Future<void> _send() async {
    final t = _ctl.text.trim();
    if (t.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await mx.send(widget.roomId, t);
      _ctl.clear();
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _invite() async {
    final u = await showDialog<({String id, String name})>(context: context, builder: (_) => const _PeoplePicker());
    if (u == null) return;
    try { await mx.invite(widget.roomId, u.id); if (mounted) toast(context, '${u.name} invited'); } catch (e) { if (mounted) toast(context, '$e'); }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: mx,
        builder: (context, _) {
          final r = room;
          if (r == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          final msgs = r.timeline.where((e) => e.isMessage).toList().reversed.toList();
          final channel = mx.isChannel(r);
          return Scaffold(
            backgroundColor: const Color(0xFF080B15),
            appBar: AppBar(
              backgroundColor: const Color(0xFF0E1220),
              titleSpacing: 0,
              title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(mx.title(r), maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(r.topic.isNotEmpty ? r.topic : r.direct ? 'Direct message' : '${r.members} members',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.muted)),
              ]),
              actions: [
                if (!channel && !r.direct) IconButton(tooltip: 'Invite', icon: const Icon(Icons.person_add_alt), onPressed: _invite),
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'leave') {
                      await mx.leave(r.id).catchError((_) {});
                      if (context.mounted) Navigator.pop(context);
                    }
                  },
                  itemBuilder: (_) => [PopupMenuItem(value: 'leave', child: Text(channel ? 'Leave channel' : 'Leave chat'))],
                ),
              ],
            ),
            body: Column(children: [
              Expanded(
                child: msgs.isEmpty
                    ? Center(child: Text(r.atStart ? 'No messages yet. Say hi 👋' : 'Loading…', style: const TextStyle(color: C.muted)))
                    : ListView.builder(
                        controller: _scroll,
                        reverse: true,
                        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                        itemCount: msgs.length,
                        itemBuilder: (_, i) {
                          final e = msgs[i], me = e.sender == mx.userId;
                          final firstOfRun = i == msgs.length - 1 || msgs[i + 1].sender != e.sender;
                          return Align(
                            alignment: me ? Alignment.centerRight : Alignment.centerLeft,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .78),
                              child: Container(
                                margin: EdgeInsets.only(top: firstOfRun ? 10 : 2),
                                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                                decoration: BoxDecoration(
                                  color: me ? const Color(0xFF3A2F12) : const Color(0xFF161C2E),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: me ? const Color(0x55FFCF5A) : C.line),
                                ),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                  if (!me && firstOfRun && !r.direct)
                                    Text(mx.nameOf(r.id, e.sender), style: const TextStyle(fontWeight: FontWeight.w700, color: C.acc, fontSize: 13)),
                                  SelectableText(e.body, style: const TextStyle(fontSize: 15, height: 1.35)),
                                  const SizedBox(height: 2),
                                  Text(_time(e.ts), style: const TextStyle(color: C.muted, fontSize: 11)),
                                ]),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                  child: Row(children: [
                    Expanded(child: TextField(
                      controller: _ctl, minLines: 1, maxLines: 5, maxLength: 4000, textInputAction: TextInputAction.send, onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: 'Message ${mx.title(r)}', counterText: '', isDense: true, filled: true,
                        fillColor: const Color(0x14FFFFFF), border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                    )),
                    const SizedBox(width: 8),
                    IconButton.filled(onPressed: _sending ? null : _send, icon: const Icon(Icons.send_rounded), tooltip: 'Send'),
                  ]),
                ),
              ),
            ]),
          );
        },
      );
}

class _PeoplePicker extends StatefulWidget {
  const _PeoplePicker();
  @override
  State<_PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends State<_PeoplePicker> {
  List<({String id, String name})> _list = [];
  Timer? _t;
  @override
  void dispose() { _t?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: const Color(0xFF141A2C),
        title: const Text('Invite someone'),
        content: SizedBox(width: 360, child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(autofocus: true, decoration: const InputDecoration(hintText: 'Search by name'), onChanged: (v) {
            _t?.cancel();
            _t = Timer(const Duration(milliseconds: 300), () async {
              if (v.trim().length < 2) { setState(() => _list = []); return; }
              final l = await mx.people(v.trim()).catchError((_) => <({String id, String name})>[]);
              if (mounted) setState(() => _list = l);
            });
          }),
          const SizedBox(height: 8),
          for (final u in _list) ListTile(leading: const Icon(Icons.person_outline), title: Text(u.name), onTap: () => Navigator.pop(context, u)),
          if (_list.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('People appear here once they have used chat.', style: TextStyle(color: C.muted, fontSize: 13))),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
      );
}

class NewGroupPage extends StatefulWidget {
  const NewGroupPage({super.key});
  @override
  State<NewGroupPage> createState() => _NewGroupPageState();
}

class _NewGroupPageState extends State<NewGroupPage> {
  final _name = TextEditingController();
  final _picked = <({String id, String name})>[];
  bool _busy = false;

  Future<void> _create() async {
    if (_name.text.trim().isEmpty) { toast(context, 'Give the group a name'); return; }
    setState(() => _busy = true);
    try {
      final id = await mx.group(_name.text.trim(), [for (final p in _picked) p.id]);
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted) { setState(() => _busy = false); toast(context, '$e'); }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF0B1020),
        appBar: AppBar(backgroundColor: Colors.transparent, title: const Text('New group'), actions: [
          TextButton(onPressed: _busy ? null : _create, child: const Text('Create')),
        ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: _name, autofocus: true, maxLength: 60, decoration: const InputDecoration(labelText: 'Group name', hintText: 'e.g. Weekend explorers')),
          const SizedBox(height: 10),
          const Text('A private group: only people you invite can read it.', style: TextStyle(color: C.muted)),
          const SizedBox(height: 16),
          Row(children: [
            const Text('Members', style: TextStyle(fontWeight: FontWeight.w700)),
            const Spacer(),
            TextButton.icon(onPressed: () async {
              final u = await showDialog<({String id, String name})>(context: context, builder: (_) => const _PeoplePicker());
              if (u != null && !_picked.any((p) => p.id == u.id)) setState(() => _picked.add(u));
            }, icon: const Icon(Icons.person_add_alt), label: const Text('Add')),
          ]),
          for (final p in _picked)
            ListTile(leading: const Icon(Icons.person_outline), title: Text(p.name), trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _picked.remove(p)))),
          if (_picked.isEmpty) const Text('You can also invite people later.', style: TextStyle(color: C.muted)),
        ]),
      );
}
