import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../preview/preview_globe_view.dart';

Widget buildPlatformMapLayer(ValueListenable<EdgeInsets> ornamentInsets) =>
    PreviewGlobeView(ornamentInsets: ornamentInsets);
