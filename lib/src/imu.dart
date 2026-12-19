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

  // ---- Gyro bias (zero-offset) calibration ----
  // At rest the gyro reads ~0.8–1.2 °/s instead of 0 (seen on SABERA_H1), which inflated the
  // head-up angle and made yaw creep. Learn the bias while still and subtract it.
  double _bx = 0, _by = 0, _bz = 0;
  int _biasN = 0;
  static const double _stillRawDps = 6.0; // raw |ω| below this (and ~1 g) counts as "still"
  static const double _deadbandDps = 1.0; // residual noise ignored in head-motion integral

  /// Learned gyro bias (°/s), for display/debug.
  List<double> get gyroBias => [_bx, _by, _bz];
  bool get biasCalibrated => _biasN >= 10;

  ImuSample _correct(ImuSample s) => ImuSample(
      s.ax, s.ay, s.az, s.gx - _bx, s.gy - _by, s.gz - _bz, s.t, s.sdkPitch, s.sdkYaw);

  void _learnBias(ImuSample raw) {
    final rawMag = math.sqrt(raw.gx * raw.gx + raw.gy * raw.gy + raw.gz * raw.gz);
    final accMag = math.sqrt(raw.ax * raw.ax + raw.ay * raw.ay + raw.az * raw.az);
    if (rawMag > _stillRawDps || (accMag - 9.81).abs() > 0.8) return;
    _biasN++;
    // fast average for the first samples, then slow EMA to follow temperature drift
    final k = _biasN < 20 ? 1.0 / _biasN : 0.03;
    _bx += (raw.gx - _bx) * k;
    _by += (raw.gy - _by) * k;
    _bz += (raw.gz - _bz) * k;
  }

  void _onSample(ImuSample raw) {
    _learnBias(raw);
    final s = _correct(raw);
    final dt = _lastT == null ? 0.0 : ((s.t - _lastT!) / 1000.0).clamp(0.0, 0.1);
    _lastT = s.t;
    _lastWall = DateTime.now();
    final accPitch = math.atan2(-ImuAxes.fwd(s), ImuAxes.up(s)) * 180 / math.pi;
    // complementary filter
    pitchDeg = 0.9 * (pitchDeg + ImuAxes.pitchRate(s) * dt) + 0.1 * accPitch;
    gyroMagDps = math.sqrt(s.gx * s.gx + s.gy * s.gy + s.gz * s.gz);
    final still = gyroMagDps < 2.0;
    if (s.sdkYaw != null) {
      // SDK fusion is far better than integrating 10 Hz gyro snapshots. SDK yaw +right → negate.
      // While the head is still, absorb any SDK yaw change into the offset (stops drift creep).
      if (still && _sdkYawRaw != null) {
        _sdkYawOffset += _wrap(s.sdkYaw! - _sdkYawRaw!);
      }
      _sdkYawRaw = s.sdkYaw;
      yawDeg = -_wrap(s.sdkYaw! - _sdkYawOffset);
    } else if (!still) {
      yawDeg += ImuAxes.yawRate(s) * dt;
    }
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
        final w = math.sqrt(p * p + y * y);
        if (w > _deadbandDps) sum += (w - _deadbandDps) * dt;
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
