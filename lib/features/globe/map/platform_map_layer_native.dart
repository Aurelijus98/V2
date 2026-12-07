import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import 'globe_map_view.dart';

Widget buildPlatformMapLayer(ValueListenable<EdgeInsets> ornamentInsets) =>
    GlobeMapView(ornamentInsets: ornamentInsets);
