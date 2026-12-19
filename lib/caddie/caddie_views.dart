import 'dart:math';

import 'package:flutter/material.dart';

import 'golf_engine.dart';

double _rad(double d) => d * pi / 180;

/// 画面上の相対角（上=0, 反時計回り正）→ 単位ベクトル
Offset _screenDir(double relDeg) => Offset(-sin(_rad(relDeg)), -cos(_rad(relDeg)));

// ===================== 6a 風向きの円 =====================
class WindCircle extends StatelessWidget {
  final GolfEngine e;
  const WindCircle({super.key, required this.e});

  @override
  Widget build(BuildContext context) {
    final h = e.head, c = e.cross;
    final headTxt = h >= 0 ? '向かい ${h.toStringAsFixed(1)}' : '追い ${(-h).toStringAsFixed(1)}';
    final crossTxt = c >= 0 ? '右から ${c.toStringAsFixed(1)}' : '左から ${(-c).toStringAsFixed(1)}';
    return Column(children: [
      GestureDetector(
        onPanUpdate: (d) => e.turn(-d.delta.dx * 0.6),
        child: SizedBox(
          height: 220,
          width: double.infinity,
          child: CustomPaint(painter: _WindPainter(e.headingDeg, e.windToDeg, e.windSpeed, e.pinBearing)),
        ),
      ),
      Text('$headTxt m/s ／ $crossTxt m/s   （風 ${e.windSpeed.toStringAsFixed(1)} m/s）',
          style: const TextStyle(fontSize: 13, color: Colors.lightBlueAccent)),
      Text(e.imuOn ? '向き: IMU 連動  ${e.headingDeg.round()}°' : '円をドラッグで向きを回す  ${e.headingDeg.round()}°',
          style: const TextStyle(fontSize: 11, color: Colors.white54)),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        TextButton(onPressed: e.imuOn ? null : () => e.turn(5), child: const Text('◀ 左5°')),
        TextButton(onPressed: e.imuOn ? null : () => e.turn(-5), child: const Text('右5° ▶')),
      ]),
    ]);
  }
}

class _WindPainter extends CustomPainter {
  final double heading, windTo, speed, pinBearing;
  _WindPainter(this.heading, this.windTo, this.speed, this.pinBearing);

  void _text(Canvas canvas, String s, Offset center, {double size = 12, Color color = Colors.white70}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontSize: size, color: color)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = min(size.width, size.height) / 2 - 26;
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF16221C));
    canvas.drawCircle(
        c, r, Paint()..color = Colors.white38..style = PaintingStyle.stroke..strokeWidth = 2);
    canvas.drawCircle(
        c, r / 2, Paint()..color = Colors.white12..style = PaintingStyle.stroke..strokeWidth = 1);
    for (var a = 0; a < 360; a += 30) {
      final d = _screenDir(a.toDouble());
      final major = a % 90 == 0;
      canvas.drawLine(c + d * (r - (major ? 12 : 7)), c + d * r,
          Paint()..color = Colors.white54..strokeWidth = major ? 2 : 1);
    }
    _text(canvas, '正面', c + const Offset(0, -1) * (r + 14), color: Colors.greenAccent, size: 13);
    _text(canvas, '背中', c + const Offset(0, 1) * (r + 14));
    // ピン旗
    final pd = _screenDir(pinBearing - heading);
    final pp = c + pd * r;
    canvas.drawLine(pp, pp + const Offset(0, -18), Paint()..color = Colors.white..strokeWidth = 2);
    canvas.drawPath(
        Path()
          ..moveTo(pp.dx, pp.dy - 18)
          ..lineTo(pp.dx + 12, pp.dy - 13)
          ..lineTo(pp.dx, pp.dy - 8)
          ..close(),
        Paint()..color = Colors.redAccent);
    canvas.drawCircle(pp, 4, Paint()..color = Colors.redAccent);
    // 風矢印（吹いていく向き、長さ ∝ 風速）
    final wd = _screenDir(windTo - heading);
    final len = (speed / 9.0).clamp(0.05, 1.0) * (r - 8);
    final tail = c - wd * (len / 2);
    final tip = c + wd * (len / 2);
    final col = speed >= 4 ? Colors.orangeAccent : Colors.lightBlueAccent;
    final pw = Paint()..color = col..strokeWidth = 5..strokeCap = StrokeCap.round;
    canvas.drawLine(tail, tip, pw);
    final perp = Offset(-wd.dy, wd.dx);
    final head = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo((tip - wd * 16 + perp * 9).dx, (tip - wd * 16 + perp * 9).dy)
      ..lineTo((tip - wd * 16 - perp * 9).dx, (tip - wd * 16 - perp * 9).dy)
      ..close();
    canvas.drawPath(head, Paint()..color = col);
    canvas.drawCircle(c, 4, Paint()..color = Colors.white);
    // 自分（上向き三角）
    _text(canvas, '${speed.toStringAsFixed(1)}', c + const Offset(0, 22), size: 14, color: col);
  }

  @override
  bool shouldRepaint(covariant _WindPainter o) =>
      o.heading != heading || o.windTo != windTo || o.speed != speed || o.pinBearing != pinBearing;
}

// ===================== 6b ピンまでの距離ビュー =====================
class PinMapView extends StatefulWidget {
  final GolfEngine e;
  const PinMapView({super.key, required this.e});

  @override
  State<PinMapView> createState() => _PinMapViewState();
}

class _PinMapViewState extends State<PinMapView> {
  Pt? target;

  @override
  Widget build(BuildContext context) {
    final e = widget.e;
    final D = e.hole.distance.toDouble();
    final t = target;
    String? tTxt;
    if (t != null) {
      final b = sqrt(pow(t.x - e.x, 2) + pow(t.y - e.y, 2));
      final p = sqrt(pow(D - t.x, 2) + t.y * t.y);
      tTxt = 'ボール→地点 ${b.round()}m ／ 地点→ピン ${p.round()}m';
    }
    return Column(children: [
      Text('ピンまで ${e.remaining.round()}m（実効 ${e.playsLike.round()}m）',
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
      Text('高低差 ${e.elevText}   選択 ${e.selectedClub.name}  キャリー予想 ${e.previewCarry.round()}m',
          style: const TextStyle(fontSize: 13, color: Colors.white70)),
      const SizedBox(height: 6),
      LayoutBuilder(builder: (ctx, cons) {
        final size = Size(cons.maxWidth, 240);
        final xf = MapXform(size, D);
        return GestureDetector(
          onTapDown: (d) => setState(() => target = xf.toWorld(d.localPosition)),
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: CustomPaint(
              painter: _MapPainter(e, xf, target, e.trail.length, e.phase, e.impactProgress,
                  e.headingDeg, e.clubIndex, e.windSpeed, e.windToDeg, e.x, e.y),
            ),
          ),
        );
      }),
      Row(children: [
        Expanded(
          child: Text(tTxt ?? '図をタップで目標マーカー（レイアップ計画）',
              style: TextStyle(fontSize: 13, color: tTxt == null ? Colors.white38 : Colors.amber)),
        ),
        if (t != null) TextButton(onPressed: () => setState(() => target = null), child: const Text('消す')),
      ]),
    ]);
  }
}

class MapXform {
  final Size size;
  final double d;
  late final double scale;
  MapXform(this.size, this.d) {
    scale = min((size.width - 24) / (d + 50), (size.height - 10) / 200.0);
  }
  Offset toScreen(double x, double y) => Offset(12 + (x + 20) * scale, size.height / 2 - y * scale);
  Pt toWorld(Offset o) => Pt((o.dx - 12) / scale - 20, (size.height / 2 - o.dy) / scale);
}

class _MapPainter extends CustomPainter {
  final GolfEngine e;
  final MapXform xf;
  final Pt? target;
  final Phase phase;
  final double prog, heading, ws, wto, bx, by;
  final int trailLen, clubIdx;
  _MapPainter(this.e, this.xf, this.target, this.trailLen, this.phase, this.prog, this.heading,
      this.clubIdx, this.ws, this.wto, this.bx, this.by);

  void _text(Canvas canvas, String s, Offset p, {double size = 10, Color color = Colors.white70}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontSize: size, color: color)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final D = e.hole.distance.toDouble();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF1B5E20));
    // フェアウェイ
    final fl = xf.toScreen(-10, 22), fr = xf.toScreen(D, -22);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromPoints(fl, fr), const Radius.circular(14)),
        Paint()..color = const Color(0xFF2E7D32));
    // グリーン
    final pin = xf.toScreen(D, 0);
    canvas.drawCircle(pin, 20 * xf.scale, Paint()..color = const Color(0xFF66BB6A));
    // ティー
    canvas.drawRect(Rect.fromCenter(center: xf.toScreen(0, 0), width: 8, height: 8), Paint()..color = Colors.brown);
    // ボール位置（飛行中はアニメ）
    var ball = xf.toScreen(e.x, e.y);
    if (phase == Phase.impact) {
      final f = e.flightFrom;
      ball = xf.toScreen(f.x + (e.x - f.x) * prog, f.y + (e.y - f.y) * prog);
    }
    final b0 = xf.toScreen(e.x, e.y);
    // 同心円 50m
    for (var r = 50; r <= 400; r += 50) {
      final rr = r * xf.scale;
      canvas.drawCircle(b0, rr,
          Paint()..color = Colors.white24..style = PaintingStyle.stroke..strokeWidth = 1);
      _text(canvas, '${r}m', b0 + Offset(0, -rr) + const Offset(0, 0), size: 9);
    }
    // 軌跡
    if (e.trail.length > 1) {
      final path = Path()..moveTo(xf.toScreen(e.trail[0].x, e.trail[0].y).dx, xf.toScreen(e.trail[0].x, e.trail[0].y).dy);
      for (final p in e.trail.skip(1)) {
        final s = xf.toScreen(p.x, p.y);
        path.lineTo(s.dx, s.dy);
      }
      canvas.drawPath(path, Paint()..color = Colors.yellowAccent..style = PaintingStyle.stroke..strokeWidth = 2);
      for (final p in e.trail) {
        canvas.drawCircle(xf.toScreen(p.x, p.y), 3, Paint()..color = Colors.yellowAccent);
      }
    }
    // 照準線
    final a = heading * pi / 180;
    final dir = Offset(cos(a), -sin(a)); // 画面: x右, y上が正
    final carry = e.previewCarry;
    canvas.drawLine(b0, b0 + dir * (carry * 1.4 * xf.scale),
        Paint()..color = Colors.cyanAccent.withValues(alpha: 0.5)..strokeWidth = 1.5);
    final cm = b0 + dir * (carry * xf.scale);
    canvas.drawCircle(cm, 5, Paint()..color = Colors.cyanAccent..style = PaintingStyle.stroke..strokeWidth = 2);
    _text(canvas, '${e.selectedClub.name} ${carry.round()}m', cm + const Offset(0, -12),
        size: 10, color: Colors.cyanAccent);
    // ピン旗
    canvas.drawLine(pin, pin + const Offset(0, -16), Paint()..color = Colors.white..strokeWidth = 2);
    canvas.drawPath(
        Path()
          ..moveTo(pin.dx, pin.dy - 16)
          ..lineTo(pin.dx + 10, pin.dy - 12)
          ..lineTo(pin.dx, pin.dy - 8)
          ..close(),
        Paint()..color = Colors.redAccent);
    // 目標マーカー
    final t = target;
    if (t != null) {
      final ts = xf.toScreen(t.x, t.y);
      canvas.drawLine(b0, ts, Paint()..color = Colors.amber..strokeWidth = 1.5);
      canvas.drawLine(ts, pin, Paint()..color = Colors.amber.withValues(alpha: 0.6)..strokeWidth = 1.5);
      canvas.drawCircle(ts, 7, Paint()..color = Colors.amber..style = PaintingStyle.stroke..strokeWidth = 2);
      canvas.drawCircle(ts, 2, Paint()..color = Colors.amber);
    }
    canvas.drawCircle(ball, 6, Paint()..color = Colors.white);
    canvas.drawCircle(ball, 6, Paint()..color = Colors.black54..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(covariant _MapPainter o) => true;
}

// ===================== IMPACT 横から見た弧 =====================
class SideArcView extends StatelessWidget {
  final GolfEngine e;
  const SideArcView({super.key, required this.e});

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      SizedBox(
        height: 90,
        width: double.infinity,
        child: CustomPaint(painter: _ArcPainter(e.lastDistance.toDouble(), e.lastApex, e.impactProgress)),
      ),
      Text('頂点 ${e.lastApex.round()}m ／ 滞空 ${e.lastHang.toStringAsFixed(1)}s ／ ${e.lastDistance}m',
          style: const TextStyle(fontSize: 12, color: Colors.white70)),
    ]);
  }
}

class _ArcPainter extends CustomPainter {
  final double carry, apex, prog;
  _ArcPainter(this.carry, this.apex, this.prog);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)),
        Paint()..color = const Color(0xFF0D2A3A));
    const pad = 16.0;
    final w = size.width - pad * 2;
    final gy = size.height - 12;
    final sc = max(carry, 20.0);
    final sy = (size.height - 30) / max(apex, 8.0);
    canvas.drawLine(Offset(pad, gy), Offset(pad + w, gy), Paint()..color = Colors.green..strokeWidth = 3);
    Offset pt(double t) => Offset(pad + w * t * (carry / sc), gy - 4 * apex * t * (1 - t) * sy);
    final path = Path()..moveTo(pad, gy);
    for (var i = 1; i <= 40; i++) {
      final p = pt(i / 40);
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path, Paint()..color = Colors.white24..style = PaintingStyle.stroke..strokeWidth = 1.5);
    final cur = Path()..moveTo(pad, gy);
    final n = (40 * prog).round();
    for (var i = 1; i <= n; i++) {
      final p = pt(i / 40);
      cur.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(cur, Paint()..color = Colors.yellowAccent..style = PaintingStyle.stroke..strokeWidth = 2.5);
    canvas.drawCircle(pt(prog), 6, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _ArcPainter o) => o.prog != prog || o.carry != carry || o.apex != apex;
}

class MeterPainter extends CustomPainter {
  final double value;
  MeterPainter(this.value);

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6));
    canvas.drawRRect(r, Paint()..color = Colors.white12);
    final fillW = size.width * value / 100;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, fillW, size.height), const Radius.circular(6)),
      Paint()..color = (value - 80).abs() < 8 ? Colors.greenAccent : Colors.lightBlueAccent,
    );
    final sx = size.width * 0.8;
    canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), Paint()..color = Colors.amber..strokeWidth = 3);
  }

  @override
  bool shouldRepaint(covariant MeterPainter o) => o.value != value;
}
