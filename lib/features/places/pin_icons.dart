import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'my_places.dart';

/// Maps a persisted [PinIcon] to its crisp Lucide icon glyph.
IconData pinIconData(PinIcon icon) => switch (icon) {
  PinIcon.pin => LucideIcons.mapPin,
  PinIcon.home => LucideIcons.house,
  PinIcon.work => LucideIcons.briefcase,
  PinIcon.star => LucideIcons.star,
  PinIcon.heart => LucideIcons.heart,
  PinIcon.food => LucideIcons.utensils,
  PinIcon.coffee => LucideIcons.coffee,
  PinIcon.tent => LucideIcons.tent,
  PinIcon.mountain => LucideIcons.mountain,
  PinIcon.camera => LucideIcons.camera,
  PinIcon.flag => LucideIcons.flag,
  PinIcon.shopping => LucideIcons.shoppingBag,
};
