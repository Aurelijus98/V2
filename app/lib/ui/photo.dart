// Nuotrauka iš serverio (kešuojama) arba iš telefono (data: adresas – demo režime pridėtos vietos).
import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

final _mem = <String, Uint8List>{};
Uint8List? _bytes(String url) {
  if (!url.startsWith('data:')) return null;
  return _mem[url] ??= () {
    try { return UriData.parse(url).contentAsBytes(); } catch (_) { return Uint8List(0); }
  }();
}

class Photo extends StatelessWidget {
  final String url;
  final String? placeholder;
  final BoxFit fit;
  const Photo(this.url, {super.key, this.placeholder, this.fit = BoxFit.cover});

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) return const SizedBox();
    final b = _bytes(url);
    if (b != null) return Image.memory(b, fit: fit, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox());
    return CachedNetworkImage(
      imageUrl: url, fit: fit, fadeInDuration: const Duration(milliseconds: 250),
      placeholder: placeholder == null || placeholder == url ? null : (_, _) => Photo(placeholder!, fit: fit),
      errorWidget: (_, _, _) => const SizedBox(),
    );
  }
}

/// Kad būtų galima naudoti ir kaip fono paveikslėlį (DecorationImage)
ImageProvider photoProvider(String url) {
  final b = _bytes(url);
  return b != null ? MemoryImage(b) : CachedNetworkImageProvider(url);
}

String toDataUrl(Uint8List jpeg) => 'data:image/jpeg;base64,${base64Encode(jpeg)}';
