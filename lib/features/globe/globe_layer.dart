import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import 'space/space_globe_view.dart';

/// The globe itself: the photoreal space view on every platform.
Widget buildGlobeLayer(ValueListenable<EdgeInsets> ornamentInsets) =>
    SpaceGlobeView(ornamentInsets: ornamentInsets);
