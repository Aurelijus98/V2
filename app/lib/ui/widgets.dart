// Bendri sąsajos elementai: spalvos (kaip svetainėje), „stiklo“ pilulės, balsavimas ▲▼, vardo užklausa, pranešimai.
import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../format.dart';
import '../models.dart';

class C {
  static const txt = Color(0xFFEEF2FB), muted = Color(0xFF9AA7C4), acc = Color(0xFFFFCF5A), acc2 = Color(0xFFFF4D6D);
  static const glass = Color(0x9E0E1220), glassDark = Color(0xB80A0E1A), line = Color(0x1FFFFFFF), bg = Color(0xFF03050B);
  static const card = Color(0xF20E1220);
  static const fab = LinearGradient(colors: [Color(0xFFFFD76E), Color(0xFFFF8A5B)], begin: Alignment.topLeft, end: Alignment.bottomRight);
}

Color hexColor(String s, [Color fallback = const Color(0xFF556677)]) {
  final h = s.replaceFirst('#', '');
  final v = int.tryParse(h.length == 3 ? h.split('').map((c) => '$c$c').join() : h, radix: 16);
  return v == null ? fallback : Color(0xFF000000 | v);
}

/// Pusiau permatoma „stiklo“ pilulė (kaip svetainės viršutinė juosta)
class Glass extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final Color color;
  const Glass({super.key, required this.child, this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6), this.radius = 99, this.color = C.glassDark});
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius), border: Border.all(color: C.line)),
            child: child,
          ),
        ),
      );
}

class Pill extends StatelessWidget {
  final String text;
  final bool warn;
  const Pill(this.text, {super.key, this.warn = false});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: warn ? const Color(0x33FFCF5A) : const Color(0x1FFFFFFF),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: warn ? const Color(0x66FFCF5A) : C.line),
        ),
        child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: warn ? C.acc : C.txt)),
      );
}

class Tag extends StatelessWidget {
  final String text;
  final bool dim;
  const Tag(this.text, {super.key, this.dim = false});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: dim ? const Color(0x14FFFFFF) : const Color(0x29FFFFFF), borderRadius: BorderRadius.circular(99)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: dim ? C.muted : C.txt)),
      );
}

class ChipButton extends StatelessWidget {
  final String label;
  final bool on;
  final VoidCallback onTap;
  const ChipButton(this.label, {super.key, required this.on, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: on ? const Color(0xF2EEF2FB) : const Color(0xB3141A2C),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: on ? Colors.transparent : C.line),
          ),
          child: Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? const Color(0xFF111522) : C.txt)),
        ),
      );
}

void toast(BuildContext context, String msg, {int ms = 2600}) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(
    content: Text(msg, textAlign: TextAlign.center),
    duration: Duration(milliseconds: ms),
    behavior: SnackBarBehavior.floating,
    backgroundColor: const Color(0xEE141A2C),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    margin: const EdgeInsets.fromLTRB(40, 0, 40, 160), // virš ＋ mygtuko ir apatinės juostos
  ));
}

/// Vardas prieš pirmą balsą / komentarą (kaip svetainėje)
Future<bool> ensureName(BuildContext context) async {
  if (myName().isNotEmpty) return true;
  final ctl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: const Color(0xFF141A2C),
      title: const Text('What should we call you?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Shown next to your photos, votes and comments.', style: TextStyle(color: C.muted)),
        const SizedBox(height: 12),
        TextField(controller: ctl, autofocus: true, maxLength: 40, decoration: const InputDecoration(hintText: 'Your name or nickname'),
            onSubmitted: (_) => Navigator.pop(c, true)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue')),
      ],
    ),
  );
  if (ok == true && ctl.text.trim().isNotEmpty) { await setMyName(ctl.text); return true; }
  return false;
}

// ▲ score ▼ – sinchronizuojama tarp srauto ir kortelės (kaip svetainės onVote)
final voteBus = StreamController<(String id, int score, int my)>.broadcast();

class VoteWidget extends StatefulWidget {
  final Spot spot;
  final Store store;
  final bool vertical;
  const VoteWidget({super.key, required this.spot, required this.store, this.vertical = false});
  @override
  State<VoteWidget> createState() => VoteWidgetState();
}

class VoteWidgetState extends State<VoteWidget> {
  StreamSubscription? _sub;
  Spot get s => widget.spot;

  @override
  void initState() {
    super.initState();
    _sub = voteBus.stream.listen((e) {
      if (e.$1 == s.id && (e.$2 != s.score || e.$3 != s.myVote) && mounted) setState(() { s.score = e.$2; s.myVote = e.$3; });
    });
  }

  @override
  void dispose() { _sub?.cancel(); super.dispose(); }

  void upvote() { if (s.myVote != 1) _cast(1); }

  Future<void> _cast(int v) async {
    if (!await ensureName(context)) return;
    final next = s.myVote == v ? 0 : v, prev = (s.score, s.myVote);
    setState(() { s.score += next - s.myVote; s.myVote = next; });
    HapticFeedback.selectionClick();
    try {
      final r = await widget.store.vote(s.id, next);
      if (!mounted) return;
      setState(() { s.score = r.score; s.myVote = r.myVote; });
      voteBus.add((s.id, s.score, s.myVote));
      if (next == 1) widget.store.track('like', s.id);
    } catch (e) {
      if (!mounted) return;
      setState(() { s.score = prev.$1; s.myVote = prev.$2; });
      toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final up = s.myVote == 1, down = s.myVote == -1;
    Widget arrow(String t, bool on, Color c, int v) => InkResponse(
          onTap: () => _cast(v),
          radius: 22,
          child: Padding(padding: const EdgeInsets.all(6), child: Text(t, style: TextStyle(fontSize: 18, color: on ? c : C.txt))),
        );
    final num = Text(fmtNum(s.score), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: up ? C.acc : down ? const Color(0xFF7FA7FF) : C.txt));
    final children = [arrow('▲', up, C.acc, 1), num, arrow('▼', down, const Color(0xFF7FA7FF), -1)];
    return Container(
      padding: widget.vertical ? const EdgeInsets.symmetric(vertical: 4) : const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(color: const Color(0x2EFFFFFF), borderRadius: BorderRadius.circular(99)),
      child: widget.vertical ? Column(mainAxisSize: MainAxisSize.min, children: children) : Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}
