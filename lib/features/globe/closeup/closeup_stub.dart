import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../space/globe_camera.dart';
import 'closeup_port.dart';

/// A close-up renderer and the widget that hosts it.
typedef CloseupLayer = ({CloseupPort port, Widget widget});

/// Android/iOS: no close-up yet; the space view covers every zoom.
CloseupLayer? createCloseup({
  required ValueNotifier<GlobeCamera> camera,
  required ValueListenable<EdgeInsets> insets,
  required double handoverZoom,
}) => null;
