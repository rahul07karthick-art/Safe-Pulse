import 'package:flutter/services.dart';

const _channel = MethodChannel('safepulse/notifications');

abstract final class EmergencyDialer {
  /// Opens the phone dialer with the number filled in. Android ACTION_DIAL is
  /// intentional: the user must choose whether to place a call.
  static Future<bool> openDialer(String number) async {
    if (number != '112' && number != '108') return false;
    try {
      return await _channel.invokeMethod<bool>('openDialer', {'number': number}) ?? false;
    } on PlatformException {
      return false;
    }
  }
}
