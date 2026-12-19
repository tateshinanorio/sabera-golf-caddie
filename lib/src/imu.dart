import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// One IMU sample from the glasses. Units: accel m/s^2, gyro deg/s, t = ms (monotonic).
/// Axis meaning is normalised on the Kotlin side / via [ImuAxes] below.
class ImuSample {
  final double ax, ay, az, gx, gy, gz;
  final int t;
  /// SDK-fused angles (deg). sdkYaw: positive = turn RIGHT (verified on device 12-19). May be null.
  final double? sdkPitch, sdkYaw;
  const ImuSample(this.ax, this.ay, this.az, this.gx, this.gy, this.gz, this.t,
      [this.sdkPitch, this.sdkYaw]);

  factory ImuSample.fromMap(Map<dynamic, dynamic> m) => ImuSample(
        (m['ax'] as num).toDouble(),
        (m['ay'] as num).toDouble(),
        (m['az'] as num).toDouble(),
        (m['gx'] as num).toDouble(),
        (m['gy'] as num).toDouble(),
        (m['gz'] as num).toDouble(),
        (m['t'] as num).toInt(),
        (m['sdkPitch'] as num?)?.toDouble(),
        (m['sdkYaw'] as num?)?.toDouble(),
      );
}

/// Axis mapping for the glasses frame. OWNER: SDK/IMU task (adjust after checking real data).
/// pitch: rotation looking down/up. yaw: turning head left/right.
class ImuAxes {
  // gravity components used for pitch: pitch = atan2(-fwd, up)
  static double fwd(ImuSample s) => s.ay; // device Y = forward (matches SDK pitch=atan2(-ay,ax))
  static double up(ImuSample s) => s.ax; // device X = up (+1g at rest)
  static double pitchRate(ImuSample s) => s.gz; // deg/s
  // Verified on device 12-19: turning left gave gx ≈ -148 → negate so positive = turn left.
  static double yawRate(ImuSample s) => -s.gx; // deg/s, positive = turn left
}

/// Head pose estimator. Pure Dart. Consumers: caddie UI.
/// - pitchDeg: negative = looking down (address posture < -25).
/// - yawDeg: integrated gyro yaw since [recenter] (no magnetometer -> relative heading), positive = left.
class HeadTracker extends ChangeNotifier {
  HeadTracker(Stream<ImuSample> source) {
    _sub = source.listen(_onSample, onError: (_) {});
  }

  StreamSubscription<ImuSample>? _sub;
  final List<ImuSample> _buf = [];
  int? _lastT;
  DateTime _lastWall = DateTime.fromMillisecondsSinceEpoch(0);

  double pitchDeg = 0;
  double yawDeg = 0;
  double gyroMagDps = 0;

  /// True if a sample arrived within the last second.
  bool get active => DateTime.now().difference(_lastWall).inMilliseconds < 1000;

  /// Looking down & nearly still (address posture).
  bool get addressing => active && pitchDeg < -25 && gyroMagDps < 15;

  double? _sdkYawRaw;
  double _sdkYawOffset = 0;

  void recenter() {
    yawDeg = 0;
    _sdkYawOffset = _sdkYawRaw ?? 0;
    notifyListeners();
  }

  static double _wrap(double d) => ((d + 180) % 360 + 360) % 360 - 180;

  void _onSample(ImuSample s) {
    final dt = _lastT == null ? 0.0 : ((s.t - _lastT!) / 1000.0).clamp(0.0, 0.1);
    _lastT = s.t;
    _lastWall = DateTime.now();
    final accPitch = math.atan2(-ImuAxes.fwd(s), ImuAxes.up(s)) * 180 / math.pi;
    // complementary filter
    pitchDeg = 0.9 * (pitchDeg + ImuAxes.pitchRate(s) * dt) + 0.1 * accPitch;
    if (s.sdkYaw != null) {
      // SDK fusion is far better than integrating 10 Hz gyro snapshots. SDK yaw +right → negate.
      _sdkYawRaw = s.sdkYaw;
      yawDeg = -_wrap(s.sdkYaw! - _sdkYawOffset);
    } else {
      yawDeg += ImuAxes.yawRate(s) * dt;
    }
    gyroMagDps = math.sqrt(s.gx * s.gx + s.gy * s.gy + s.gz * s.gz);
    _buf.add(s);
    if (_buf.length > 400) _buf.removeRange(0, _buf.length - 400);
    notifyListeners();
  }

  /// Head motion angle (deg) = ∫ sqrt(pitchRate² + yawRate²) dt over [tMs-windowMs, tMs+windowMs].
  /// tMs is in the IMU clock: use [lastSampleT] captured at impact, call >= windowMs later.
  double headMotionDeg(int tMs, {int windowMs = 200}) {
    double sum = 0;
    int? prev;
    for (final s in _buf) {
      if (s.t < tMs - windowMs || s.t > tMs + windowMs) continue;
      if (prev != null) {
        final dt = (s.t - prev) / 1000.0;
        final p = ImuAxes.pitchRate(s), y = ImuAxes.yawRate(s);
        sum += math.sqrt(p * p + y * y) * dt;
      }
      prev = s.t;
    }
    return sum;
  }

  int? get lastSampleT => _lastT;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
