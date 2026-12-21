import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android: tiene viva l'app mentre scarica un aggiornamento, cosi' il
/// download continua anche passando ad altre app, con la notifica.
class UpdateKeepAlive {
  const UpdateKeepAlive._();

  static const _channel = MethodChannel('dev.milanko.dartpdf/update_service');
  static int _users = 0;

  static void start() {
    if (_users++ == 0) _invoke('start');
  }

  static void progress(double? fraction) {
    if (_users == 0 || fraction == null) return;
    _invoke('progress', {'percent': (fraction * 100).clamp(0, 100).floor()});
  }

  static void stop() {
    if (_users == 0) return;
    if (--_users == 0) _invoke('stop');
  }

  static void _invoke(String method, [Object? arguments]) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    unawaited(_channel
        .invokeMethod<void>(method, arguments)
        .catchError((Object _) {}));
  }
}
