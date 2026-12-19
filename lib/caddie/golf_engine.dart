import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../src/imu.dart';

enum Phase { preShot, swing, impact, postShot, holeDone, gameOver }

const phaseNames = {
  Phase.preShot: 'PRE_SHOT',
  Phase.swing: 'SWING',
  Phase.impact: 'IMPACT',
  Phase.postShot: 'POST_SHOT',
  Phase.holeDone: 'HOLE_DONE',
  Phase.gameOver: 'GAME_OVER',
};

class HoleDef {
  final int par;
  final int distance;
  final int elev; // ピンの高低差 m（+ = 打ち上げ）
  const HoleDef(this.par, this.distance, this.elev);
}

const holes = [HoleDef(4, 360, 4), HoleDef(3, 145, -8), HoleDef(5, 480, 2)];

class Club {
  final String name;
  final int carry;
  final double launch; // 打ち出し角 deg
  const Club(this.name, this.carry, this.launch);
}

// 飛距離の短い順（SW → 1W）
const clubs = [
  Club('SW', 80, 45),
  Club('PW', 110, 35),
  Club('9I', 130, 31),
  Club('8I', 140, 27),
  Club('7I', 150, 23),
  Club('6I', 160, 20),
  Club('5I', 170, 18),
  Club('3W', 200, 14),
  Club('1W', 220, 12),
];

class Pt {
  final double x, y;
  const Pt(this.x, this.y);
}

double _rad(double d) => d * pi / 180;
double _deg(double r) => r * 180 / pi;
double normDeg(double a) {
  var r = a % 360;
  if (r > 180) r -= 360;
  if (r <= -180) r += 360;
  return r;
}

/// 正面基準の相対角(反時計回り正) → 8方向矢印
String arrow8(double relDeg) {
  const a = ['↑', '↖', '←', '↙', '↓', '↘', '→', '↗'];
  final i = (normDeg(relDeg) / 45).round() % 8;
  return a[i < 0 ? i + 8 : i];
}

class GolfEngine extends ChangeNotifier {
  final Random _rnd = Random();

  Phase phase = Phase.preShot;
  int holeIndex = 0;
  int shots = 0;
  int putts = 0;

  // 位置 (ティー=原点, ピン=(D,0), y 左が正)
  double x = 0, y = 0;
  final List<Pt> trail = [const Pt(0, 0)];

  // 風（世界方位）
  double windToDeg = 0;
  double windSpeed = 0;
  double _baseTo = 0, _baseSpeed = 0;

  // 向き
  double headingDeg = 0;
  // measured swing metrics (IMU)
  double swingAddrPitch = 0, swingAimDeg = 0, swingTempo = 0, swingPeakDps = 0;
  bool swingImu = false;
  bool imuOn = false;
  HeadTracker? tracker;
  DateTime? _addrSince;

  int clubIndex = 0;
  bool manualClub = false;

  double swingValue = 0;
  bool headUpFlag = false;
  double headUpDeg = 0;
  String judgment = '';
  int lastDistance = 0;
  double lastLateral = 0; // 左が正
  double lastApex = 0;
  double lastHang = 0;
  double lastShotDir = 0;
  Pt flightFrom = const Pt(0, 0);
  bool onGreen = false;
  double impactProgress = 0; // 0..1
  bool _resolving = false;

  final List<int?> holeStrokes = [null, null, null];

  Timer? _tick;
  Timer? _impactTimer;
  Timer? _windTimer;
  Timer? _resolveTimer;
  final Stopwatch _sw = Stopwatch();

  GolfEngine() {
    _newHoleWind();
    _autoClub();
  }

  HoleDef get hole => holes[holeIndex];
  int get strokeCount => shots + putts;
  double get elev => hole.elev.toDouble();

  int get totalScore {
    var t = 0;
    for (var i = 0; i < holes.length; i++) {
      final s = holeStrokes[i];
      if (s != null) t += s - holes[i].par;
    }
    return t;
  }

  double get remaining => sqrt(pow(hole.distance - x, 2) + y * y);
  double get pinBearing => _deg(atan2(-y, hole.distance - x));

  // ---- wind ----
  double headAt(double dirDeg) => -windSpeed * cos(_rad(windToDeg - dirDeg));
  double crossAt(double dirDeg) => windSpeed * sin(_rad(windToDeg - dirDeg));
  double get head => headAt(headingDeg);
  double get cross => crossAt(headingDeg);
  static double windAdj(double head) => head > 0 ? head * 3 : head * 2;

  String get windLabel {
    final h = head, c = cross;
    final hs = h > 1 ? '向かい' : (h < -1 ? '追い' : '');
    final cs = c > 1 ? '左' : (c < -1 ? '右' : '');
    if (hs.isEmpty && cs.isEmpty) return '無風';
    return '$hs$cs';
  }

  double get playsLike => remaining + elev + windAdj(head);

  int _recIndex(double need) {
    for (var i = 0; i < clubs.length; i++) {
      if (clubs[i].carry >= need) return i;
    }
    return clubs.length - 1;
  }

  int get recommendedIndex => _recIndex(playsLike);
  Club get recommended => clubs[recommendedIndex];
  Club get selectedClub => clubs[clubIndex];

  /// 選択クラブをフルパワーで打ったときの予想キャリー
  double get previewCarry {
    final c = selectedClub.carry.toDouble();
    final r = max(remaining, 1.0);
    return max(0, c - windAdj(head) - elev * 0.5 * min(1.0, c / r));
  }

  String get advice {
    final noWind = _recIndex(remaining);
    final rec = recommendedIndex;
    if (rec == noWind) return '';
    final n = (rec - noWind).abs();
    final dir = rec > noWind ? '上げ' : '下げ';
    return '風・高低差：$n番手$dir推奨（${clubs[noWind].name} → ${clubs[rec].name}）';
  }

  String get adviceShort {
    final noWind = _recIndex(remaining);
    final rec = recommendedIndex;
    if (rec == noWind) return '';
    return '（${(rec - noWind).abs()}番手${rec > noWind ? '上げ' : '下げ'}）';
  }

  void _newHoleWind() {
    _baseTo = _rnd.nextDouble() * 360 - 180;
    _baseSpeed = _rnd.nextDouble() * 7;
    _jitterWind();
  }

  void _jitterWind() {
    windToDeg = normDeg(_baseTo + (_rnd.nextDouble() * 40 - 20));
    windSpeed = ((_baseSpeed + (_rnd.nextDouble() * 2 - 1)).clamp(0.0, 7.0) * 10).round() / 10;
  }

  void _autoClub() {
    clubIndex = recommendedIndex;
    manualClub = false;
  }

  // ---- heading ----
  void turn(double deg) {
    if (imuOn) return;
    headingDeg = normDeg(headingDeg + deg);
    if (!manualClub && phase == Phase.preShot) clubIndex = recommendedIndex;
    notifyListeners();
  }

  /// 定期的に呼ぶ: IMU から向き更新・自動スイング
  void updateImu() {
    final t = tracker;
    final on = t != null && t.active;
    var changed = on != imuOn;
    imuOn = on;
    if (on) {
      final h = normDeg(pinBearing + t.yawDeg);
      if ((normDeg(h - headingDeg)).abs() > 0.5) {
        headingDeg = h;
        changed = true;
        if (!manualClub && phase == Phase.preShot) clubIndex = recommendedIndex;
      }
      if (phase == Phase.preShot && t.addressing) {
        _addrSince ??= DateTime.now();
        if (DateTime.now().difference(_addrSince!).inMilliseconds >= 600) {
          _addrSince = null;
          mainAction();
          return;
        }
      } else {
        _addrSince = null;
      }
    } else {
      _addrSince = null;
    }
    if (changed) notifyListeners();
  }

  // ---- actions ----
  void mainAction() {
    switch (phase) {
      case Phase.preShot:
        _startSwing();
        break;
      case Phase.swing:
        if (!_resolving) _doImpact();
        break;
      case Phase.postShot:
        _afterPost();
        break;
      case Phase.holeDone:
        holdAction();
        break;
      case Phase.gameOver:
      case Phase.impact:
        break;
    }
  }

  void secondaryAction() {
    if (phase == Phase.preShot) {
      clubIndex = (clubIndex + 1) % clubs.length;
      manualClub = true;
      notifyListeners();
    } else if (phase == Phase.swing) {
      headUpFlag = true;
      notifyListeners();
    }
  }

  void holdAction() {
    if (phase == Phase.holeDone) {
      holeIndex++;
      _resetHole();
    } else if (phase == Phase.gameOver) {
      holeIndex = 0;
      for (var i = 0; i < holeStrokes.length; i++) {
        holeStrokes[i] = null;
      }
      _resetHole();
    }
  }

  void _resetHole() {
    shots = 0;
    putts = 0;
    x = 0;
    y = 0;
    trail
      ..clear()
      ..add(const Pt(0, 0));
    onGreen = false;
    phase = Phase.preShot;
    _newHoleWind();
    if (!imuOn) headingDeg = 0;
    _autoClub();
    notifyListeners();
  }

  /// 風を当てる: プレイヤー正面から吹いてくる向きに風速を加算
  void windBlow(bool pressing) {
    _windTimer?.cancel();
    _windTimer = null;
    if (!pressing || phase != Phase.preShot) return;
    _windTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (phase != Phase.preShot) {
        _windTimer?.cancel();
        return;
      }
      // 正面から来る風 = 背中側へ吹く: ベクトル加算
      final to = _rad(headingDeg + 180);
      var vx = windSpeed * cos(_rad(windToDeg)) + 0.3 * cos(to);
      var vy = windSpeed * sin(_rad(windToDeg)) + 0.3 * sin(to);
      var sp = sqrt(vx * vx + vy * vy);
      if (sp > 9.0) {
        vx *= 9.0 / sp;
        vy *= 9.0 / sp;
        sp = 9.0;
      }
      windSpeed = (sp * 10).round() / 10;
      if (sp > 0.01) windToDeg = _deg(atan2(vy, vx));
      if (!manualClub) clubIndex = recommendedIndex;
      notifyListeners();
    });
  }

  void _startSwing() {
    phase = Phase.swing;
    headUpFlag = false;
    swingValue = 0;
    _resolving = false;
    final tr0 = tracker;
    swingImu = tr0 != null && tr0.active;
    swingAddrPitch = swingImu ? tr0!.pitchDeg : 0;
    swingPeakDps = 0;
    _sw
      ..reset()
      ..start();
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 33), (_) {
      final ph = (_sw.elapsedMilliseconds % 1200) / 1200;
      swingValue = (ph < 0.5 ? ph * 2 : (1 - ph) * 2) * 100;
      final tg = tracker;
      if (tg != null && tg.active) swingPeakDps = max(swingPeakDps, tg.gyroMagDps);
      notifyListeners();
    });
    notifyListeners();
  }

  void _doImpact() {
    _tick?.cancel();
    _tick = null;
    final v = swingValue;
    final t = tracker;
    swingTempo = _sw.elapsedMilliseconds / 1000.0;
    if (t != null && t.active) {
      swingPeakDps = max(swingPeakDps, t.gyroMagDps);
      var a = normDeg(headingDeg - pinBearing);
      if (a > 180) a -= 360;
      // World frame is CCW-positive (left = +), so heading − pin > 0 means facing LEFT of the pin.
      swingAimDeg = -a; // + = facing right of pin (display: R), − = left (L)
    }
    if (t != null && t.active && t.lastSampleT != null) {
      final ts = t.lastSampleT!;
      _resolving = true;
      notifyListeners();
      _resolveTimer = Timer(const Duration(milliseconds: 250), () {
        _resolve(v, t.headMotionDeg(ts));
      });
    } else {
      _resolve(v, null);
    }
  }

  void _resolve(double v, double? imuDeg) {
    _resolving = false;
    final e = (v - 80).abs();
    final p = min(v / 80, 1.1);
    double deg;
    if (imuDeg != null) {
      deg = imuDeg;
    } else {
      deg = 2 + e * 0.4 + _rnd.nextDouble() * 3;
      if (headUpFlag) deg += 15 + _rnd.nextDouble() * 10;
    }
    headUpDeg = (deg * 10).round() / 10;
    judgment = headUpDeg < 10 ? 'NICE_SHOT' : (headUpDeg >= 15 ? 'HEAD_UP_WARNING' : 'OK');

    final shotDir = normDeg(headingDeg - (v - 80) * 0.25);
    lastShotDir = shotDir;
    final h = headAt(shotDir);
    final c = crossAt(shotDir);
    final club = selectedClub;
    final base = club.carry * p * (judgment == 'HEAD_UP_WARNING' ? 0.75 : 1.0);
    final r0 = max(remaining, 1.0);
    var carry = base - windAdj(h) - elev * 0.5 * min(1.0, base / r0);
    if (carry < 0) carry = 0;
    lastApex = carry * tan(_rad(club.launch)) / 4;
    lastHang = 2 + lastApex / 15;
    final drift = c * lastHang * 1.5;
    final a = _rad(shotDir);
    flightFrom = Pt(x, y);
    final nx = x + carry * cos(a) + drift * -sin(a);
    final ny = y + carry * sin(a) + drift * cos(a);
    // ピン方向基準の左右ずれ
    final dx = hole.distance - x, dy = -y;
    final dl = max(sqrt(dx * dx + dy * dy), 0.001);
    final vx = nx - x, vy = ny - y;
    lastLateral = (dx / dl) * vy - (dy / dl) * vx;
    lastDistance = carry.round();
    x = nx;
    y = ny;
    trail.add(Pt(x, y));
    shots++;
    onGreen = remaining <= 20;
    if (!imuOn) headingDeg = pinBearing;
    phase = Phase.impact;
    impactProgress = 0;
    _sw
      ..reset()
      ..start();
    _impactTimer?.cancel();
    _impactTimer = Timer.periodic(const Duration(milliseconds: 33), (t) {
      impactProgress = (_sw.elapsedMilliseconds / 1500).clamp(0.0, 1.0);
      if (impactProgress >= 1) {
        t.cancel();
        phase = Phase.postShot;
      }
      notifyListeners();
    });
    notifyListeners();
  }

  void _afterPost() {
    if (onGreen || shots >= 10) {
      putts = onGreen ? (remaining <= 3 ? 1 : 2) : 0;
      holeStrokes[holeIndex] = shots + putts;
      phase = holeIndex >= holes.length - 1 ? Phase.gameOver : Phase.holeDone;
    } else {
      phase = Phase.preShot;
      _jitterWind();
      if (!imuOn) headingDeg = pinBearing;
      _autoClub();
    }
    notifyListeners();
  }

  // ---- text ----
  static String fmtScore(int s) => s == 0 ? '±0' : (s > 0 ? '+$s' : '$s');

  static String scoreName(int diff) {
    switch (diff) {
      case -2:
        return 'Eagle';
      case -1:
        return 'Birdie';
      case 0:
        return 'Par';
      case 1:
        return 'Bogey';
      case 2:
        return 'Double Bogey';
      default:
        return diff > 0 ? '+$diff' : '$diff';
    }
  }

  String get judgmentText {
    switch (judgment) {
      case 'NICE_SHOT':
        return 'NICE SHOT！頭が残った';
      case 'HEAD_UP_WARNING':
        return 'HEAD UP！顔が早く上がった';
      default:
        return 'まずまず';
    }
  }

  String get elevText => '${hole.elev >= 0 ? '+' : ''}${hole.elev}m';

  String glassText() {
    switch (phase) {
      case Phase.preShot:
        final pinArrow = arrow8(pinBearing - headingDeg);
        final windArrow = arrow8(windToDeg - headingDeg);
        final up = hole.elev >= 0 ? '↑' : '↓';
        return 'PIN $pinArrow ${remaining.round()}m (${playsLike.round()})\n'
            '風 $windArrow ${windSpeed.toStringAsFixed(1)} $windLabel\n'
            '${selectedClub.name} $up$elevText\n'
            '${shots + 1}打目 Par${hole.par}';
      case Phase.swing:
        return '● ADDRESS\n頭を残して…';
      case Phase.impact:
      case Phase.postShot:
        final head = judgment == 'HEAD_UP_WARNING'
            ? 'HEAD UP $headUpDeg°'
            : judgment == 'NICE_SHOT'
                ? 'NICE $headUpDeg°'
                : 'OK $headUpDeg°';
        final lat = lastLateral.abs().round();
        final side = lat == 0 ? '' : (lastLateral > 0 ? ' 左${lat}m' : ' 右${lat}m');
        return '$head\n${lastDistance}m$side\n残 ${remaining.round()}m${onGreen ? ' ON' : ''}\nTAP→次';
      case Phase.holeDone:
        final s = holeStrokes[holeIndex] ?? 0;
        return 'H${holeIndex + 1} $s打 ${scoreName(s - hole.par).toUpperCase()}\n'
            '通算 ${fmtScore(totalScore)}\n長押し→次H';
      case Phase.gameOver:
        return 'ROUND END\n通算 ${fmtScore(totalScore)}\n長押し→再開';
    }
  }

  Map<String, dynamic> toJson() {
    final board = <Map<String, dynamic>>[];
    for (var i = 0; i < holes.length; i++) {
      final done = holeStrokes[i] != null;
      final playing = i == holeIndex && !done;
      board.add({
        'hole': i + 1,
        'par': holes[i].par,
        'strokes': done ? holeStrokes[i] : (playing ? strokeCount : 0),
        'status': done ? 'DONE' : (playing ? 'PLAYING' : 'UPCOMING'),
      });
    }
    return {
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'phase': phaseNames[phase],
      'pre_shot': {
        'hole': holeIndex + 1,
        'par': hole.par,
        'distance_to_pin_m': remaining.round(),
        'plays_like_m': playsLike.round(),
        'elevation_m': hole.elev,
        'wind_speed_mps': windSpeed,
        'wind_to_deg': windToDeg.round(),
        'heading_deg': headingDeg.round(),
        'imu': imuOn,
        'recommended_club': recommended.name,
      },
      'post_shot': {
        'head_up_deg': headUpDeg,
        'judgment': judgment,
        'stroke_count': strokeCount,
        'total_score': totalScore,
      },
      'scoreboard': board,
    };
  }

  @override
  void dispose() {
    _tick?.cancel();
    _impactTimer?.cancel();
    _windTimer?.cancel();
    _resolveTimer?.cancel();
    super.dispose();
  }
}
