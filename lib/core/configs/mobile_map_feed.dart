import 'package:flutter/foundation.dart';

bool get supportsMobileMapFeed =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);
