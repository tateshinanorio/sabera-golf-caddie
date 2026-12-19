import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

import '../src/glasses_sdk.dart';
import 'caddie_views.dart';
import 'glass_mirror.dart';
import 'glass_radar.dart';
import 'golf_engine.dart';

class CaddiePage extends StatefulWidget {
  const CaddiePage({super.key});

  @override
  State<CaddiePage> createState() => _CaddiePageState();
}

class _CaddiePageState extends State<CaddiePage> {
  final GolfEngine e = GolfEngine();
  StreamSubscription<GlassConnectionState>? _connSub;
  StreamSubscription<GestureType>? _gestureSub;
  bool _connected = false;
  bool _inTeleprompter = false;
  bool _entering = false;
  String _lastSent = '';
  bool _forcePending = false;
  DateTime _lastSendAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _throttle;
  Timer? _keepAlive;
  Timer? _imuPoll;
  bool _sending = false;
  HeadTracker? _tracker;
  bool _radar = true;
  bool _radarInit = true;
  bool _radarImgBusy = false;
  String _radarTextKey = '';
  String _radarImgKey = '';
  DateTime _radarImgAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _radarTextAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _radarTimer;
  bool _bgSent = false;
  bool _detail = false;
  bool _trans = false;
  String _detailSent = '';
  DateTime? _detailSentAt;
  int? _detailImgId;
  bool _detailReentered = false;
  // weather (real data, open-meteo)
  Timer? _wxTimer;
  bool _wxOk = false;
  double _wxTemp = 0, _wxHum = 0, _wxSpeed = 0, _wxDir = 0;
  int _wxCode = 0;

  static String _wxWord(int c) {
    if (c == 0) return 'CLEAR';
    if (c <= 3) return 'CLOUDY';
    if (c == 45 || c == 48) return 'FOG';
    if (c >= 51 && c <= 67) return 'RAIN';
    if (c >= 71 && c <= 77) return 'SNOW';
    if (c >= 80 && c <= 82) return 'SHOWER';
    if (c >= 95) return 'STORM';
    return 'CLOUDY';
  }

  static String _compass(double d) {
    const n = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    return n[(((d % 360) + 360) % 360 / 45).round() % 8];
  }

  Future<void> _fetchWeather() async {
    final cl = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await cl
          .getUrl(Uri.parse('https://api.open-meteo.com/v1/forecast?latitude=35.956&longitude=136.184'
              '&current=temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m,wind_direction_10m'
              '&wind_speed_unit=ms'))
          .timeout(const Duration(seconds: 5));
      final res = await req.close().timeout(const Duration(seconds: 5));
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 5));
      final cur = (jsonDecode(body) as Map)['current'] as Map;
      _wxTemp = (cur['temperature_2m'] as num).toDouble();
      _wxHum = (cur['relative_humidity_2m'] as num).toDouble();
      _wxCode = (cur['weather_code'] as num).toInt();
      _wxSpeed = (cur['wind_speed_10m'] as num).toDouble();
      _wxDir = (cur['wind_direction_10m'] as num).toDouble();
      _wxOk = true;
      if (mounted) setState(() {});
    } catch (_) {
    } finally {
      cl.close(force: true);
    }
  }

  Widget _wxLine() => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          _wxOk
              ? '鯖江 ${_wxWord(_wxCode)} ${_wxTemp.toStringAsFixed(1)}°C ${_wxHum.round()}% '
                  '風 ${_compass(_wxDir)} ${_wxSpeed.toStringAsFixed(1)}m/s（実測API）'
              : '鯖江 天気 --（取得中）',
          style: const TextStyle(fontSize: 12, color: Colors.white70),
        ),
      );
  int? _pinKey;
  int? _windKey;
  static const int _lx = 72, _rx = 360, _gy = 70;

  @override
  void initState() {
    super.initState();
    _fetchWeather();
    _wxTimer = Timer.periodic(const Duration(minutes: 10), (_) => _fetchWeather());
    e.addListener(_onEngine);
    try {
      _connSub = GlassesSdk.instance.connectionState.listen(_onConn, onError: (_) {});
      _gestureSub = GlassesSdk.instance.gestureEvents.listen(_onGesture, onError: (_) {});
    } catch (_) {}
    _keepAlive = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_connected && _inTeleprompter) _schedule(force: true);
    });
    final last = GlassesSdk.instance.lastState;
    if (last != null && last.connected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onConn(last);
      });
    }
  }

  void _onGesture(GestureType g) {
    switch (g) {
      case GestureType.singleTap:
        // Radar screen: single tap freezes / releases the pin & wind direction.
        // (Swing starts by looking down = auto address, or by hold.)
        if (_radar && e.phase == Phase.preShot) {
          _frozen = !_frozen;
          _frozenHeading = e.headingDeg;
          if (mounted) setState(() {});
          break;
        }
        e.mainAction();
        break;
      case GestureType.doubleTap:
        e.secondaryAction();
        break;
      case GestureType.hold:
        if (e.phase == Phase.preShot) {
          _frozen = false;
          e.mainAction(); // start swing manually
        } else {
          e.holdAction();
        }
        break;
    }
  }

  Future<void> _onConn(GlassConnectionState s) async {
    final was = _connected;
    _connected = s.connected;
    if (mounted) setState(() {});
    if (_connected && !was) {
      await _beginConnection();
    } else if (!_connected) {
      _inTeleprompter = false;
      _entering = false;
      _lastSent = '';
      _throttle?.cancel();
    }
  }

  Future<void> _beginConnection() async {
    if (_entering || _inTeleprompter) return; // 二重呼び出し防止
    _entering = true;
    try {
      // The 台本 screen may have left the official teleprompter scrolling with text on top:
      // stop it, clear it and close any old canvas before drawing the radar.
      await GlassesSdk.instance.sendTeleprompterStatus('READY');
      await GlassesSdk.instance.sendTeleprompterContent(' ');
      await GlassesSdk.instance.closeCanvas();
      await Future.delayed(const Duration(milliseconds: 300));
    } catch (_) {}
    try {
      await GlassesSdk.instance.enterTeleprompterPage();
    } catch (_) {}
    await Future.delayed(const Duration(milliseconds: 800));
    if (!mounted || !_connected) {
      _entering = false;
      return;
    }
    _inTeleprompter = true;
    _entering = false;
    _lastSent = '';
    _schedule(force: true);
    _startImu();
  }

  Future<void> _startImu() async {
    if (_tracker != null) return;
    try {
      _tracker = HeadTracker(GlassesSdk.instance.imuEvents);
      e.tracker = _tracker;
    } catch (_) {
      _tracker = null;
      return;
    }
    try {
      await GlassesSdk.instance.startImu();
    } catch (_) {}
    // Auto-recenter once the first IMU samples arrive: current facing = pin direction.
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted && _tracker != null && _tracker!.active) _tracker!.recenter();
    });
    _imuPoll?.cancel();
    _imuPoll = Timer.periodic(const Duration(milliseconds: 100), (_) {
      e.updateImu();
      if (mounted) setState(() {});
    });
  }

  void _onEngine() {
    if (mounted) setState(() {});
    _schedule();
  }

  double _rel(double a) {
    var d = (a + 180) % 360;
    if (d < 0) d += 360;
    return d - 180;
  }

  String _lr(double d) {
    final v = d.round();
    if (v == 0) return '正面0°';
    return v > 0 ? '左$v°' : '右${-v}°';
  }

  String _radarStatus() {
    switch (e.phase) {
      case Phase.swing:
        return 'ADDRESS';
      case Phase.impact:
      case Phase.postShot:
        final h = e.headUpDeg;
        if (e.judgment == 'HEAD_UP_WARNING') return 'HEAD UP $h°';
        if (e.judgment == 'NICE_SHOT') return 'NICE $h°';
        return 'OK $h°';
      case Phase.holeDone:
        return 'HOLE ${e.holeIndex + 1} END';
      case Phase.gameOver:
        return 'ROUND END';
      case Phase.preShot:
        return _frozen ? 'HOLD' : '';
      default:
        return '';
    }
  }

  bool _frozen = false;
  double _frozenHeading = 0;

  void _radarSchedule({bool force = false}) {
    if (force) {
      _radarTextKey = '';
    }
    if (_radarTimer?.isActive ?? false) return;
    _radarTimer = Timer(const Duration(milliseconds: 400), _radarFlush);
  }

  String _detailText() {
    final par = e.hole.par;
    if (e.phase == Phase.holeDone || e.phase == Phase.gameOver) {
      final st = e.holeStrokes[e.holeIndex] ?? e.strokeCount;
      final head = e.phase == Phase.gameOver ? 'ROUND END' : 'HOLE ${e.holeIndex + 1} END';
      return '$head\n'
          '$st打 / Par$par  ${GolfEngine.scoreName(st - par).toUpperCase()}\n'
          '通算 ${GolfEngine.fmtScore(e.totalScore)}\n'
          '${e.phase == Phase.gameOver ? '長押しで再開' : '長押しで次ホールへ'}';
    }
    final title = e.judgment == 'HEAD_UP_WARNING'
        ? 'HEAD UP WARNING'
        : e.judgment == 'NICE_SHOT'
            ? 'NICE SHOT'
            : 'OK';
    final lat = e.lastLateral.abs().round();
    final side = lat == 0 ? '' : (e.lastLateral > 0 ? '  左${lat}m' : '  右${lat}m');
    return '$title  ヘッドアップ ${e.headUpDeg}°\n'
        '飛距離 ${e.lastDistance}m$side\n'
        '最高点 ${e.lastApex.round()}m  打出し ${e.selectedClub.launch.round()}°\n'
        '残り ${e.remaining.round()}m (実効 ${e.playsLike.round()}m)${e.onGreen ? ' ON GREEN' : ''}\n'
        '${e.strokeCount}打目終了 / Par$par  通算 ${GolfEngine.fmtScore(e.totalScore)}\n'
        'タップで次へ';
  }

  /// Compact (mostly ASCII) detail lines for canvas text: total must stay well under ~190 bytes.
  List<String> _detailCanvasLines() {
    final par = e.hole.par;
    if (e.phase == Phase.holeDone || e.phase == Phase.gameOver) {
      final st = e.holeStrokes[e.holeIndex] ?? e.strokeCount;
      return [
        e.phase == Phase.gameOver ? 'ROUND END' : 'HOLE${e.holeIndex + 1} END',
        '$st / Par$par ${GolfEngine.scoreName(st - par).toUpperCase()}',
        'TOTAL ${GolfEngine.fmtScore(e.totalScore)}',
        e.phase == Phase.gameOver ? 'HOLD: RESTART' : 'HOLD: NEXT HOLE',
      ];
    }
    final title = e.judgment == 'HEAD_UP_WARNING'
        ? 'HEAD UP'
        : e.judgment == 'NICE_SHOT'
            ? 'NICE SHOT'
            : 'OK';
    final lat = e.lastLateral.abs().round();
    final side = lat == 0 ? '' : (e.lastLateral > 0 ? ' L${lat}m' : ' R${lat}m');
    return [
      '$title ${e.headUpDeg}°',
      'CARRY ${e.lastDistance}m$side',
      'APEX ${e.lastApex.round()}m LA${e.selectedClub.launch.round()}°',
      'PIN ${e.remaining.round()}m (${e.playsLike.round()})${e.onGreen ? ' ON' : ''}',
      '${e.strokeCount}/Par$par ${GolfEngine.fmtScore(e.totalScore)}',
    ];
  }

  DashData _dashData() {
    final d = DashData();
    final par = e.hole.par;
    d.par = par;
    d.holeNo = e.holeIndex + 1;
    d.wxOk = _wxOk;
    d.wxTemp = _wxTemp;
    d.wxHum = _wxHum;
    d.wxSpeed = _wxSpeed;
    d.wxDir = _wxDir;
    d.wxCode = _wxCode;
    d.wxWord = _wxWord(_wxCode);
    d.wxCompass = _compass(_wxDir);
    d.holeStrokes = List<int?>.from(e.holeStrokes);
    d.holePars = [for (final h in holes) h.par];
    if (e.phase == Phase.holeDone || e.phase == Phase.gameOver) {
      final st = e.holeStrokes[e.holeIndex] ?? e.strokeCount;
      d.holeEnd = true;
      d.gameOver = e.phase == Phase.gameOver;
      d.strokes = st;
      d.scoreName = GolfEngine.scoreName(st - par).toUpperCase();
      d.diffStr = GolfEngine.fmtScore(st - par);
      return d;
    }
    d.imu = e.swingImu;
    d.headDeg = e.headUpDeg.toDouble();
    d.judgeWord = e.judgment == 'HEAD_UP_WARNING' ? 'HEAD UP' : e.judgment == 'NICE_SHOT' ? 'NICE' : 'OK';
    d.addrPitch = e.swingAddrPitch;
    d.aimDeg = e.swingAimDeg;
    d.tempo = (e.swingTempo * 10).round() / 10;
    d.peakDps = e.swingPeakDps;
    return d;
  }

  Future<void> _dumpPanels(List<Uint8List> panels, bool b) async {
    if (!kDebugMode) return;
    try {
      for (var i = 0; i < panels.length; i++) {
        final g = panels[i];
        final rgba = Uint8List(g.length * 4);
        for (var k = 0; k < g.length; k++) {
          rgba[k * 4] = rgba[k * 4 + 1] = rgba[k * 4 + 2] = g[k];
          rgba[k * 4 + 3] = 255;
        }
        final comp = Completer<ui.Image>();
        ui.decodeImageFromPixels(rgba, GlassRadar.panel, GlassRadar.panel, ui.PixelFormat.rgba8888, comp.complete);
        final img = await comp.future;
        final bd = await img.toByteData(format: ui.ImageByteFormat.png);
        final t = DateTime.now().millisecondsSinceEpoch;
        await File('${Directory.systemTemp.path}/dash_${t}_$i.png').writeAsBytes(bd!.buffer.asUint8List());
      }
    } catch (_) {}
  }

  Future<bool> _radarDetailStep() async {
    final want = e.phase == Phase.postShot || e.phase == Phase.holeDone || e.phase == Phase.gameOver;
    if (_trans) return true;
    if (want && !_detail) {
      _trans = true;
      // Stay on the canvas (switching to the teleprompter page after closeCanvas was dropped
      // by the glasses): remove radar images, details are sent as canvas text elements.
      for (final id in const [6, 7, 1, 2]) {
        try {
          await GlassMirror.remove(id).timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      // Hide radar labels/status (they overlapped the details): overwrite with blanks.
      try {
        await GlassesSdk.instance.sendCanvasTexts([
          for (final id in const [3, 4, 5]) {'id': id, 'x': 0, 'y': 0, 'w': 10, 'h': 10, 'text': ' '},
        ]).timeout(const Duration(seconds: 2));
      } catch (_) {}
      // NICE SHOT celebration (animated). Each frame gets its own unused id and the previous one is
      // removed only after the next is shown — remove+resend of the same id was dropped by the glasses.
      if (e.phase == Phase.postShot && e.judgment == 'NICE_SHOT') {
        const frames = [(0, 0.6, false), (3, 1.0, false), (4, 1.0, true)];
        int? prev;
        for (final (id, scale, alt) in frames) {
          try {
            final n = GlassRadar.burstSize(scale);
            final img = await GlassRadar.niceBurstFrame(scale, alt);
            await GlassMirror.send(id, (576 - n) ~/ 2, (360 - n) ~/ 2, n, n, img)
                .timeout(const Duration(seconds: 3));
            if (prev != null) {
              await GlassMirror.remove(prev).timeout(const Duration(seconds: 2));
            }
          } catch (_) {}
          prev = id;
          await Future.delayed(const Duration(milliseconds: 450));
        }
        await Future.delayed(const Duration(milliseconds: 700));
        try {
          await GlassMirror.remove(prev!).timeout(const Duration(seconds: 2));
        } catch (_) {}
        await Future.delayed(const Duration(milliseconds: 300));
      }
      _detail = true;
      _detailSent = '';
      _detailSentAt = null;
      _detailImgId = null;
      _detailReentered = false;
      _trans = false;
    } else if (!want && _detail) {
      _trans = true;
      try {
        await GlassMirror.close();
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 500));
      _detail = false;
      _radarInit = true;
      _bgSent = false;
      _radarTextKey = '';
      _pinKey = null;
      _windKey = null;
      _trans = false;
    }
    if (_detail) {
      final dd = _dashData();
      final t = dd.key();
      final now = DateTime.now();
      final age = _detailSentAt == null ? 1 << 30 : now.difference(_detailSentAt!).inMilliseconds;
      // Dashboard = 3 image panels. Sent only when the content changes; the new set goes out under
      // the alternate id set, then the old set is removed (never remove+resend the same id).
      if (t != _detailSent) {
        _detailSent = t;
        _detailSentAt = now;
        final old = _detailImgId; // 1 = set A, 2 = set B
        final useB = old == 1;
        final ids = useB ? const [6, 7, 0] : const [1, 2, 5];
        try {
          final panels = await GlassRadar.dashboardPanels(dd);
          _dumpPanels(panels, useB);
          const xs = [12, 200, 388];
          for (var i = 0; i < 3; i++) {
            await GlassMirror.send(ids[i], xs[i], 60, GlassRadar.panel, GlassRadar.panel, panels[i])
                .timeout(const Duration(seconds: 3));
          }
          _detailImgId = useB ? 2 : 1;
          if (old != null) {
            await Future.delayed(const Duration(milliseconds: 400));
            for (final id in (useB ? const [1, 2, 5] : const [6, 7, 0])) {
              await GlassMirror.remove(id).timeout(const Duration(seconds: 2));
            }
          }
        } catch (_) {}
      }
      if (age < 0) _detailReentered = true; // keep field used
      return true;
    }
    return false;
  }

  Future<void> _radarFlush() async {
    if (!_connected || !_inTeleprompter || !_radar) return;
    if (await _radarDetailStep()) {
      if (_connected && _radar) _radarTimer = Timer(const Duration(milliseconds: 300), _radarFlush);
      return;
    }
    if (_frozen && e.phase != Phase.preShot) _frozen = false;
    final hd = _frozen ? _frozenHeading : e.headingDeg;
    final pinRel = _rel(e.pinBearing - hd);
    final windRel = _rel(e.windToDeg - hd);
    final pin5 = (pinRel / 5).round() * 5;
    final wind5 = (windRel / 5).round() * 5;
    final status = _radarStatus();
    final pinLabel = 'PIN ${_lr(pinRel)} ${e.remaining.round()}m';
    final windLabel = '風 ${_lr(windRel)} ${e.windSpeed.toStringAsFixed(1)}m/s';
    final textKey = '$pinLabel|$windLabel|$status';
    try {
      if ((textKey != _radarTextKey && DateTime.now().difference(_radarTextAt).inMilliseconds >= 400) || _radarInit) {
        final els = <Map<String, dynamic>>[
          {'id': 3, 'x': 20, 'y': 222, 'w': 256, 'h': 40, 'text': pinLabel},
          {'id': 4, 'x': 300, 'y': 222, 'w': 256, 'h': 40, 'text': windLabel},
          if (status.isNotEmpty) {'id': 5, 'x': 188, 'y': 2, 'w': 200, 'h': 40, 'text': status},
        ];
        final init = _radarInit;
        _radarInit = false;
        _radarTextKey = textKey;
        _radarTextAt = DateTime.now();
        await GlassesSdk.instance.sendCanvasTexts(els, initial: init).timeout(const Duration(seconds: 2));
      }
      if (!_bgSent) {
        _bgSent = true;
        final bg = await GlassRadar.background();
        await GlassMirror.send(1, _lx, _gy, GlassRadar.bg, GlassRadar.bg, bg)
            .timeout(const Duration(seconds: 3));
        await GlassMirror.send(2, _rx, _gy, GlassRadar.bg, GlassRadar.bg, bg)
            .timeout(const Duration(seconds: 3));
        _pinKey = null;
        _windKey = null;
      }
      final since = DateTime.now().difference(_radarImgAt).inMilliseconds;
      if (since >= 200 && !_radarImgBusy) {
        final windIdx = (((-windRel) / 22.5).round() % 16 + 16) % 16;
        if (pin5 != _pinKey) {
          _radarImgBusy = true;
          _pinKey = pin5;
          _radarImgAt = DateTime.now();
          const cx = GlassRadar.bg / 2.0, rr = 54.0;
          final a = -pin5 * pi / 180;
          final x = (_lx + cx + sin(a) * rr - GlassRadar.dotSize / 2).round();
          final y = (_gy + cx - cos(a) * rr - GlassRadar.dotSize / 2).round();
          final d = await GlassRadar.dot();
          await GlassMirror.remove(6).timeout(const Duration(seconds: 2));
          await GlassMirror.send(6, x, y, GlassRadar.dotSize, GlassRadar.dotSize, d)
              .timeout(const Duration(seconds: 2));
          _radarImgBusy = false;
        } else if (windIdx != _windKey) {
          _radarImgBusy = true;
          _windKey = windIdx;
          _radarImgAt = DateTime.now();
          const cx = GlassRadar.bg / 2.0, rr = 46.0;
          final a = windIdx * 22.5 * pi / 180;
          final x = (_rx + cx + sin(a) * rr - GlassRadar.arrowSize / 2).round();
          final y = (_gy + cx - cos(a) * rr - GlassRadar.arrowSize / 2).round();
          final d = await GlassRadar.arrow(windIdx);
          await GlassMirror.remove(7).timeout(const Duration(seconds: 2));
          await GlassMirror.send(7, x, y, GlassRadar.arrowSize, GlassRadar.arrowSize, d)
              .timeout(const Duration(seconds: 2));
          _radarImgBusy = false;
        }
      }
    } catch (_) {
      _radarImgBusy = false;
    }
    if (_connected && _radar) {
      _radarTimer = Timer(const Duration(milliseconds: 200), _radarFlush);
    }
  }

  Future<void> _setRadar(bool on) async {
    if (on == _radar) return;
    setState(() => _radar = on);
    if (!_connected || !_inTeleprompter) return;
    if (on) {
      _radarInit = true;
      _bgSent = false;
      _radarTextKey = '';
      _radarImgAt = DateTime.fromMillisecondsSinceEpoch(0);
      _radarSchedule(force: true);
    } else {
      _radarTimer?.cancel();
      try {
        await GlassMirror.close();
        await GlassesSdk.instance.enterTeleprompterPage();
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 800));
      _lastSent = '';
      _schedule(force: true);
    }
  }

  void _schedule({bool force = false}) {
    if (!_connected || !_inTeleprompter) return;
    if (_radar) {
      _radarSchedule(force: force);
      return;
    }
    final t = e.glassText();
    if (!force && t == _lastSent) {
      return;
    }
    if (force) _forcePending = true;
    if (_throttle?.isActive ?? false) return;
    final since = DateTime.now().difference(_lastSendAt).inMilliseconds;
    final wait = since >= 400 ? 0 : 400 - since;
    _throttle = Timer(Duration(milliseconds: wait), _flush);
  }

  Future<void> _flush() async {
    final force = _forcePending;
    _forcePending = false;
    // 最新テキストを送る
    final t = e.glassText();
    if (!_connected || !_inTeleprompter) return;
    if (_sending) {
      _schedule(force: force);
      return;
    }
    if (t == _lastSent && !force) return;
    _sending = true;
    _lastSendAt = DateTime.now();
    try {
      await GlassesSdk.instance.sendTeleprompterContent(t).timeout(const Duration(seconds: 2));
      _lastSent = t;
    } catch (_) {}
    _sending = false;
    if (_connected && e.glassText() != _lastSent) _schedule();
  }

  @override
  void dispose() {
    _wxTimer?.cancel();
    _connSub?.cancel();
    _gestureSub?.cancel();
    _throttle?.cancel();
    _radarTimer?.cancel();
    _keepAlive?.cancel();
    _imuPoll?.cancel();
    e.removeListener(_onEngine);
    e.tracker = null;
    _tracker?.dispose();
    e.dispose();
    super.dispose();
  }

  String get _mainLabel {
    switch (e.phase) {
      case Phase.preShot:
        return '構える';
      case Phase.swing:
        return 'インパクト！';
      case Phase.impact:
        return '飛行中…';
      case Phase.postShot:
        return '次へ';
      case Phase.holeDone:
        return '次ホールへ';
      case Phase.gameOver:
        return 'ラウンド終了';
    }
  }

  @override
  Widget build(BuildContext context) {
    final glass = e.glassText();
    return Theme(
      data: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF0E1512),
      ),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Sabae Caddie'),
          backgroundColor: const Color(0xFF16221C),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _connected ? Colors.green.shade800 : Colors.grey.shade800,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _connected ? 'グラス接続中' : '未接続：スマホ単体モード',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: _buttons(),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _header(),
            const SizedBox(height: 4),
            _wxLine(),
            _imuRow(),
            const SizedBox(height: 4),
            Row(children: [
              const Text('グラス表示: ', style: TextStyle(fontSize: 12)),
              SegmentedButton<bool>(
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: true, label: Text('レーダー')),
                  ButtonSegment(value: false, label: Text('テキスト')),
                ],
                selected: {_radar},
                onSelectionChanged: (v) => _setRadar(v.first),
              ),
            ]),
            const SizedBox(height: 4),
            _statusBox(),
            const SizedBox(height: 8),
            _card(WindCircle(e: e)),
            const SizedBox(height: 8),
            _card(PinMapView(e: e)),
            if (e.phase == Phase.impact || e.phase == Phase.postShot) ...[
              const SizedBox(height: 8),
              _card(SideArcView(e: e)),
            ],
            const SizedBox(height: 12),
            _scoreboard(),
            const SizedBox(height: 12),
            _glassPreview(glass),
            const SizedBox(height: 8),
            ExpansionTile(
              title: const Text('状態JSON', style: TextStyle(fontSize: 12)),
              children: [
                SelectableText(
                  const JsonEncoder.withIndent('  ').convert(e.toJson()),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 10),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(Widget child) => Container(
        decoration: BoxDecoration(
          color: const Color(0xFF16221C),
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(10),
        child: child,
      );

  Widget _imuRow() {
    final t = _tracker;
    final on = e.imuOn && t != null;
    return Row(children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: on ? Colors.teal.shade800 : Colors.grey.shade800,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          on
              ? 'IMU ON  pitch ${t.pitchDeg.round()}° yaw ${t.yawDeg.round()}°'
              : 'IMU なし',
          style: const TextStyle(fontSize: 11),
        ),
      ),
      const Spacer(),
      OutlinedButton(
        style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)),
        onPressed: t == null ? null : () => t.recenter(),
        child: const Text('向きリセット', style: TextStyle(fontSize: 12)),
      ),
    ]);
  }

  Widget _header() {
    final sc = e.totalScore;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _stat('Hole', '${e.holeIndex + 1}/${holes.length}'),
        _stat('Par', '${e.hole.par}'),
        _stat('打数', '${e.strokeCount}'),
        _stat('通算', GolfEngine.fmtScore(sc)),
      ],
    );
  }

  Widget _stat(String l, String v) => Column(children: [
        Text(l, style: const TextStyle(fontSize: 11, color: Colors.white54)),
        Text(v, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
      ]);

  Widget _statusBox() {
    final children = <Widget>[
      Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Chip(
          label: Text(
              '選択 ${e.selectedClub.name} (${e.selectedClub.carry}m)  推奨 ${e.recommended.name}',
              style: const TextStyle(fontSize: 12)),
          visualDensity: VisualDensity.compact,
        ),
      ]),
      if (e.advice.isNotEmpty && e.phase == Phase.preShot)
        Text(e.advice, style: const TextStyle(color: Colors.amber, fontSize: 12)),
    ];
    if (e.phase == Phase.swing) {
      children.addAll([
        Text('スイングメーター  ${e.swingValue.round()}${e.headUpFlag ? "  (顔を上げた!)" : ""}',
            style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 4),
        SizedBox(
          height: 28,
          child: CustomPaint(size: const Size(double.infinity, 28), painter: MeterPainter(e.swingValue)),
        ),
      ]);
    }
    if (e.phase == Phase.postShot) children.add(_judgment());
    if (e.phase == Phase.holeDone || e.phase == Phase.gameOver) children.add(_holeResult());
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  Widget _judgment() {
    final color = e.judgment == 'NICE_SHOT'
        ? Colors.greenAccent
        : e.judgment == 'HEAD_UP_WARNING'
            ? Colors.redAccent
            : Colors.amber;
    final text = e.judgment == 'NICE_SHOT'
        ? 'NICE SHOT'
        : e.judgment == 'HEAD_UP_WARNING'
            ? 'HEAD UP WARNING'
            : 'OK';
    final lat = e.lastLateral.abs().round();
    final side = lat == 0 ? '' : (e.lastLateral > 0 ? '  左${lat}m' : '  右${lat}m');
    final title = Text(text, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: color));
    return Center(
      child: Column(children: [
        if (e.judgment == 'NICE_SHOT')
          // Original celebration: elastic pop-in + rotating rays (replays every shot via key).
          TweenAnimationBuilder<double>(
            key: ValueKey('nice-${e.holeIndex}-${e.strokeCount}'),
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 1400),
            builder: (context, t, child) => SizedBox(
              height: 110,
              child: Stack(alignment: Alignment.center, children: [
                Transform.rotate(
                  angle: t * 1.2,
                  child: CustomPaint(
                    size: const Size(220, 110),
                    painter: _RaysPainter(color.withValues(alpha: (1 - t) * 0.8 + 0.2)),
                  ),
                ),
                Transform.scale(
                  scale: Curves.elasticOut.transform(t.clamp(0.0, 1.0)) * 1.4,
                  child: child,
                ),
              ]),
            ),
            child: Text('NICE SHOT!',
                style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: color, shadows: [
                  Shadow(color: color, blurRadius: 18),
                ])),
          )
        else
          title,
        Text('ヘッドアップ ${e.headUpDeg}°   飛距離 ${e.lastDistance}m$side',
            style: TextStyle(color: color, fontSize: 14)),
      ]),
    );
  }

  Widget _holeResult() {
    final txt = e.phase == Phase.gameOver
        ? 'ラウンド終了  通算 ${GolfEngine.fmtScore(e.totalScore)}'
        : 'H${e.holeIndex + 1} 終了 ${e.holeStrokes[e.holeIndex]}打 '
            '${GolfEngine.scoreName((e.holeStrokes[e.holeIndex] ?? 0) - e.hole.par)}';
    return Center(
      child: Text(txt,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.lightGreenAccent)),
    );
  }

  Future<void> _glassScreenshot() async {
    String msg;
    try {
      final b = await GlassesSdk.instance.captureScreenshot().timeout(const Duration(seconds: 15));
      if (b == null || b.isEmpty) {
        msg = 'グラスSS: 空';
      } else {
        final path = '/data/data/jp.jig.sabera.app.sample.flutter/files/glass_ss_${DateTime.now().millisecondsSinceEpoch}.png';
        await File(path).writeAsBytes(b);
        msg = 'グラスSS保存 ${b.length}B';
      }
    } catch (err) {
      msg = 'グラスSS失敗: $err';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _buttons() {
    final secondaryEnabled = e.phase == Phase.preShot || e.phase == Phase.swing;
    final secondaryLabel = e.phase == Phase.swing ? '顔を上げる' : 'クラブ変更';
    final mainEnabled = e.phase != Phase.impact && e.phase != Phase.gameOver;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(
        width: double.infinity,
        height: 56,
        child: FilledButton(
          onPressed: mainEnabled ? e.mainAction : null,
          child: Text(_mainLabel, style: const TextStyle(fontSize: 22)),
        ),
      ),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(
          child: OutlinedButton(
            onPressed: secondaryEnabled ? e.secondaryAction : null,
            child: Text(secondaryLabel),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            onTapDown: (_) => e.windBlow(true),
            onTapUp: (_) => e.windBlow(false),
            onTapCancel: () => e.windBlow(false),
            child: Container(
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.lightBlueAccent),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text('風を当てる(長押し)',
                  style: TextStyle(color: Colors.lightBlueAccent, fontSize: 12)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: _glassScreenshot, child: const Text('グラスSS', style: TextStyle(fontSize: 12))),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            onPressed: (e.phase == Phase.holeDone || e.phase == Phase.gameOver) ? e.holdAction : null,
            child: Text(e.phase == Phase.gameOver ? 'リセット' : '次ホール'),
          ),
        ),
      ]),
    ]);
  }

  Widget _scoreboard() {
    final rows = <TableRow>[
      const TableRow(children: [
        Padding(padding: EdgeInsets.all(2), child: Text('Hole', style: TextStyle(fontSize: 11))),
        Padding(padding: EdgeInsets.all(2), child: Text('Par', style: TextStyle(fontSize: 11))),
        Padding(padding: EdgeInsets.all(2), child: Text('打数', style: TextStyle(fontSize: 11))),
        Padding(padding: EdgeInsets.all(2), child: Text('状態', style: TextStyle(fontSize: 11))),
      ]),
    ];
    for (final m in (e.toJson()['scoreboard'] as List)) {
      const st = TextStyle(fontSize: 11);
      rows.add(TableRow(children: [
        Padding(padding: const EdgeInsets.all(2), child: Text('${m['hole']}', style: st)),
        Padding(padding: const EdgeInsets.all(2), child: Text('${m['par']}', style: st)),
        Padding(padding: const EdgeInsets.all(2), child: Text('${m['strokes']}', style: st)),
        Padding(padding: const EdgeInsets.all(2), child: Text('${m['status']}', style: st)),
      ]));
    }
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: const Color(0xFF16221C),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Table(children: rows),
    );
  }

  Widget _glassPreview(String text) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('グラス表示プレビュー', style: TextStyle(fontSize: 12, color: Colors.white54)),
      const SizedBox(height: 4),
      Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 110),
        color: Colors.black,
        padding: const EdgeInsets.all(12),
        child: Text(
          text,
          style: const TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF39FF14),
            fontSize: 16,
            height: 1.4,
          ),
        ),
      ),
    ]);
  }
}

/// Rotating star rays behind the NICE SHOT title (original effect).
class _RaysPainter extends CustomPainter {
  _RaysPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final p = Paint()
      ..color = color
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 12; i++) {
      final a = i * pi / 6;
      final r0 = i.isEven ? 38.0 : 46.0;
      final r1 = i.isEven ? 54.0 : 50.0;
      canvas.drawLine(c + Offset(cos(a) * r0, sin(a) * r0),
          c + Offset(cos(a) * r1, sin(a) * r1), p);
    }
  }

  @override
  bool shouldRepaint(_RaysPainter old) => old.color != color;
}
