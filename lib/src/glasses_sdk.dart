import 'dart:typed_data';
import 'package:flutter/services.dart';

import 'gesture_type.dart';
import 'glass_connection_state.dart';
import 'imu.dart';

export 'gesture_type.dart';
export 'imu.dart';
export 'glass_connection_state.dart';

class GlassesSdk {
  GlassesSdk._();
  static final instance = GlassesSdk._();

  static const _method = MethodChannel('jp.jig.glasses.sdk/glasses');
  static const _connectionEvent =
      EventChannel('jp.jig.glasses.sdk/connectionState');
  static const _gestureEvent =
      EventChannel('jp.jig.glasses.sdk/gestureEvents');

  Stream<GlassConnectionState>? _connectionStateStream;

  /// Last connection state received (broadcast stream does not replay it to late listeners).
  GlassConnectionState? lastState;

  Stream<GlassConnectionState> get connectionState {
    _connectionStateStream ??= _connectionEvent
        .receiveBroadcastStream()
        .map(
          (event) => lastState = GlassConnectionState.fromMap(
            event as Map<dynamic, dynamic>,
          ),
        )
        .handleError((_) => GlassConnectionState.disconnected);
    return _connectionStateStream!;
  }

  Stream<GestureType> get gestureEvents {
    return _gestureEvent
        .receiveBroadcastStream()
        .map(
          (event) =>
              GestureType.fromString((event as Map<dynamic, dynamic>)['type'] as String?),
        )
        .where((e) => e != null)
        .cast<GestureType>();
  }

  // IMU (6-axis) — native side: EventChannel 'jp.jig.glasses.sdk/imuEvents',
  // maps {ax,ay,az (m/s^2), gx,gy,gz (deg/s), t (ms)}; methods startImu/stopImu.
  static const _imuEvent = EventChannel('jp.jig.glasses.sdk/imuEvents');
  Stream<ImuSample>? _imuStream;
  Stream<ImuSample> get imuEvents {
    _imuStream ??= _imuEvent
        .receiveBroadcastStream()
        .map((e) => ImuSample.fromMap(e as Map<dynamic, dynamic>))
        .handleError((_) {});
    return _imuStream!;
  }

  Future<void> startImu() => _method.invokeMethod('startImu');
  Future<void> stopImu() => _method.invokeMethod('stopImu');

  Future<void> initialize({bool isProd = true}) async {
    await _method.invokeMethod('initialize', {'isProd': isProd});
  }

  Future<Map<String, String?>?> showSelectionDialog() async {
    final result = await _method.invokeMethod<Map<dynamic, dynamic>?>(
      'showSelectionDialog',
    );
    if (result == null) return null;
    return {
      'deviceId': result['deviceId'] as String?,
      'deviceName': result['deviceName'] as String?,
    };
  }

  Future<void> connect(String deviceId) async {
    await _method.invokeMethod('connect', {'deviceId': deviceId});
  }

  Future<void> disconnect() async {
    await _method.invokeMethod('disconnect');
  }

  // Page navigation
  Future<void> enterHomePage() => _method.invokeMethod('enterHomePage');
  Future<void> enterTeleprompterPage() =>
      _method.invokeMethod('enterTeleprompterPage');
  Future<void> enterTranslatePage() =>
      _method.invokeMethod('enterTranslatePage');

  // Content sending
  Future<void> sendTeleprompterContent(String content) =>
      _method.invokeMethod('sendTeleprompterContent', {'content': content});

  /// status: READY / STARTED / PAUSED, mode: TELEPROMPT / TRANSCRIPT / TRANSLATION
  Future<void> sendTeleprompterStatus(String status, {String mode = 'TELEPROMPT'}) =>
      _method.invokeMethod('sendTeleprompterStatus', {'status': status, 'mode': mode});

  Future<void> sendTeleprompterTime(String time) =>
      _method.invokeMethod('sendTeleprompterTime', {'time': time});
  Future<void> sendAIContent(String content) =>
      _method.invokeMethod('sendAIContent', {'content': content});
  Future<void> sendTranslateContent(String content) =>
      _method.invokeMethod('sendTranslateContent', {'content': content});
  Future<void> sendTranslateLanguage({
    required String source,
    required String target,
  }) => _method.invokeMethod('sendTranslateLanguage', {
    'source': source,
    'target': target,
  });

  // Canvas (radar gauges)
  Future<void> sendCanvasImage({
    required int id,
    required int x,
    required int y,
    required int w,
    required int h,
    required Uint8List bytes,
  }) => _method.invokeMethod('sendCanvasImage',
      {'id': id, 'x': x, 'y': y, 'w': w, 'h': h, 'bytes': bytes});
  Future<void> sendCanvasTexts(List<Map<String, dynamic>> elements,
          {bool initial = false}) =>
      _method.invokeMethod(
          'sendCanvasTexts', {'elements': elements, 'initial': initial});
  Future<Uint8List?> captureScreenshot() =>
      _method.invokeMethod<Uint8List>('captureScreenshot');
  Future<void> clearCanvas() => _method.invokeMethod('clearCanvas');
  Future<void> closeCanvas() => _method.invokeMethod('closeCanvas');
  Future<void> removeCanvasImage(int id) =>
      _method.invokeMethod('removeCanvasImage', {'id': id});
}
