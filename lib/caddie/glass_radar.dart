import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Renders a radar-style angle gauge to 8-bit grayscale (w*h bytes, black=transparent).
/// [relDeg]: angle relative to facing, positive = left. Front = top.
class GlassRadar {
  static const int size = 176;

  static const int bg = 144;
  static const int dotSize = 18;
  static const int arrowSize = 24;

  static Future<Uint8List> background() async {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.scale(bg / 176.0);
    const s = size / 2.0;
    final ctr = const ui.Offset(s, s);
    final white = ui.Paint()
      ..color = const ui.Color(0xFFFFFFFF)
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.round;
    c.drawRect(const ui.Rect.fromLTWH(0, 0, size * 1.0, size * 1.0),
        ui.Paint()..color = const ui.Color(0xFF000000));
    // rings
    c.drawCircle(ctr, 84, white..strokeWidth = 5);
    c.drawCircle(ctr, 56, white..strokeWidth = 2.5 ..color = const ui.Color(0xFF909090));
    c.drawCircle(ctr, 28, white..strokeWidth = 2.5);
    // crosshair
    white.color = const ui.Color(0xFF909090);
    c.drawLine(ui.Offset(s, 10), ui.Offset(s, size - 10.0), white..strokeWidth = 2.5);
    c.drawLine(ui.Offset(10, s), ui.Offset(size - 10.0, s), white);
    // ticks every 30deg (long at 90s)
    white.color = const ui.Color(0xFFFFFFFF);
    for (var a = 0; a < 360; a += 30) {
      final r = a * pi / 180;
      final len = a % 90 == 0 ? 14.0 : 8.0;
      final o1 = ui.Offset(s + sin(r) * 84, s - cos(r) * 84);
      final o2 = ui.Offset(s + sin(r) * (84 - len), s - cos(r) * (84 - len));
      c.drawLine(o1, o2, white..strokeWidth = 4);
    }
    // front marker (filled triangle at top, outside)
    final tri = ui.Path()
      ..moveTo(s, 1)
      ..lineTo(s - 8, 14)
      ..lineTo(s + 8, 14)
      ..close();
    c.drawPath(tri, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
    final pic = rec.endRecording();
    final img = await pic.toImage(bg, bg);
    final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    img.dispose();
    final rgba = bd!.buffer.asUint8List();
    final out = Uint8List(bg * bg);
    for (var i = 0; i < out.length; i++) {
      final r0 = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
      out[i] = max(r0, max(g, b));
    }
    return out;
  }

  static Future<Uint8List> _raster(ui.Picture pic, int n) async {
    final img = await pic.toImage(n, n);
    final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    img.dispose();
    final rgba = bd!.buffer.asUint8List();
    final out = Uint8List(n * n);
    for (var i = 0; i < out.length; i++) {
      out[i] = max(rgba[i * 4], max(rgba[i * 4 + 1], rgba[i * 4 + 2]));
    }
    return out;
  }

  static const int burst = 192;
  static Uint8List? _burstCache;

  /// Original "NICE SHOT!" celebration image: star rays + big text (192x192 gray, black = see-through).
  static Future<Uint8List> niceBurst() => niceBurstFrame(1.0, false);

  static final Map<String, Uint8List> _frameCache = {};

  /// Pixel size of a burst frame at [scale] (even number).
  static int burstSize(double scale) => ((burst * scale) ~/ 2) * 2;

  /// One animation frame of the original NICE SHOT burst. [alt] offsets the rays (twinkle).
  static Future<Uint8List> niceBurstFrame(double scale, bool alt) async {
    final key = '$scale-$alt';
    final hit = _frameCache[key];
    if (hit != null) return hit;
    final n = burstSize(scale);
    final s = n / burst;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, Rect.fromLTWH(0, 0, n.toDouble(), n.toDouble()));
    final ctr = Offset(n / 2, n / 2);
    final ray = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = 5 * s
      ..strokeCap = StrokeCap.round;
    final off = alt ? pi / 16 : 0.0;
    for (var i = 0; i < 16; i++) {
      final a = i * pi / 8 + off;
      final long = i.isEven != alt;
      final r0 = (long ? 62.0 : 72.0) * s;
      final r1 = (long ? 94.0 : 84.0) * s;
      c.drawLine(ctr + Offset(cos(a) * r0, sin(a) * r0), ctr + Offset(cos(a) * r1, sin(a) * r1), ray);
    }
    c.drawCircle(ctr, 58 * s, Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4 * s);
    for (final (txt, dy, fs) in const [('NICE', -18.0, 40.0), ('SHOT!', 22.0, 36.0)]) {
      final tp = TextPainter(
        text: TextSpan(
            text: txt,
            style: TextStyle(color: const Color(0xFFFFFFFF), fontSize: fs * s, fontWeight: FontWeight.w900)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(c, ctr + Offset(-tp.width / 2, dy * s - tp.height / 2));
    }
    return _frameCache[key] = await _raster(rec.endRecording(), n);
  }

  /// Shot details rendered as an image (canvas text elements proved unreliable on the glasses).
  static Future<Uint8List> detailImage(List<String> lines) async {
    const n = burst;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, Rect.fromLTWH(0, 0, n.toDouble(), n.toDouble()));
    final rowH = n / max(lines.length, 1);
    for (var i = 0; i < lines.length; i++) {
      final tp = TextPainter(
        text: TextSpan(
            text: lines[i],
            style: TextStyle(
                color: const Color(0xFFFFFFFF),
                fontSize: i == 0 ? 26 : 21,
                fontWeight: i == 0 ? FontWeight.w900 : FontWeight.w700)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: n - 4);
      tp.paint(c, Offset((n - tp.width) / 2, rowH * i + (rowH - tp.height) / 2));
    }
    return _raster(rec.endRecording(), n);
  }


  // ---------------- dashboard (3 panels, 176x176) ----------------
  static const int panel = 176;
  static const _w = Color(0xFFFFFFFF);
  static const _g = Color(0xFF909090);

  static void _txt(Canvas c, String t, double cx, double cy, double fs,
      {Color color = _w, FontWeight fw = FontWeight.w900, bool left = false}) {
    final tp = TextPainter(
      text: TextSpan(text: t, style: TextStyle(color: color, fontSize: fs, fontWeight: fw, height: 1.0)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: panel - 6.0);
    tp.paint(c, Offset(left ? cx : cx - tp.width / 2, cy - tp.height / 2));
  }

  static Paint _st(double w, [Color col = _w]) => Paint()
    ..color = col
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round;

  static Canvas _newPanel(ui.PictureRecorder rec, String title) {
    final c = Canvas(rec, Rect.fromLTWH(0, 0, panel.toDouble(), panel.toDouble()));
    c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(2, 2, 172, 172), const Radius.circular(10)), _st(3, _g));
    _txt(c, title, 88, 17, 17, color: _g);
    return c;
  }

  /// Dashboard panels (measured data only). Post-shot: HEAD / SWING / WEATHER.
  /// Hole end: SCORE / HOLES / WEATHER.
  static Future<List<Uint8List>> dashboardPanels(DashData d) async {
    final out = <Uint8List>[];
    ui.PictureRecorder rec;
    Canvas c;
    if (d.holeEnd) {
      rec = ui.PictureRecorder();
      c = _newPanel(rec, d.gameOver ? 'ROUND' : 'HOLE ${d.holeNo}');
      _txt(c, d.scoreName, 88, 78, d.scoreName.length > 6 ? 30 : 38);
      _txt(c, '${d.strokes}', 88, 126, 44);
      _txt(c, 'Par${d.par}  ${d.diffStr}', 88, 158, 17, color: _g);
      out.add(await _raster(rec.endRecording(), panel));
      rec = ui.PictureRecorder();
      c = _newPanel(rec, 'HOLES');
      for (var i = 0; i < d.holeStrokes.length; i++) {
        final y = 52.0 + i * 40;
        final st = d.holeStrokes[i];
        _txt(c, 'H${i + 1}', 16, y, 24, left: true, color: _g);
        _txt(c, st == null ? '-' : '$st', 100, y, 32);
        _txt(c, 'P${d.holePars[i]}', 160, y, 17, color: _g);
        if (i == d.holeNo - 1) c.drawRect(Rect.fromLTWH(8, y - 18, 160, 36), _st(2.5));
      }
      out.add(await _raster(rec.endRecording(), panel));
    } else {
      // ---- 1: HEAD gauge ----
      rec = ui.PictureRecorder();
      c = _newPanel(rec, 'HEAD');
      const ctr = Offset(88, 100);
      const r = 62.0;
      double ang(double deg) => pi + (deg.clamp(0, 30) / 30) * pi;
      c.drawArc(Rect.fromCircle(center: ctr, radius: r), pi, pi, false, _st(6, _g));
      for (var deg = 0; deg <= 30; deg += 5) {
        final a = ang(deg.toDouble());
        final big = deg % 10 == 0;
        final r1 = r + 4, r0 = r - (big ? 14 : 8);
        c.drawLine(ctr + Offset(cos(a) * r0, sin(a) * r0), ctr + Offset(cos(a) * r1, sin(a) * r1), _st(big ? 4 : 2.5));
      }
      for (final z in const [10.0, 15.0]) {
        final a = ang(z);
        final p0 = ctr + Offset(cos(a) * (r + 6), sin(a) * (r + 6));
        final p1 = ctr + Offset(cos(a) * (r + 15) - sin(a) * 6, sin(a) * (r + 15) + cos(a) * 6);
        final p2 = ctr + Offset(cos(a) * (r + 15) + sin(a) * 6, sin(a) * (r + 15) - cos(a) * 6);
        c.drawPath(Path()..moveTo(p0.dx, p0.dy)..lineTo(p1.dx, p1.dy)..lineTo(p2.dx, p2.dy)..close(), Paint()..color = _w);
      }
      if (d.imu) {
        final na = ang(d.headDeg);
        c.drawLine(ctr, ctr + Offset(cos(na) * (r - 6), sin(na) * (r - 6)), _st(6));
        c.drawCircle(ctr, 7, Paint()..color = _w);
        _txt(c, '${d.headDeg.toStringAsFixed(1)}°', 88, 128, 34);
        _txt(c, d.judgeWord, 88, 158, 22);
      } else {
        _txt(c, 'NO IMU', 88, 120, 32);
      }
      out.add(await _raster(rec.endRecording(), panel));
      // ---- 2: SWING ----
      rec = ui.PictureRecorder();
      c = _newPanel(rec, 'SWING');
      if (!d.imu) {
        _txt(c, 'NO IMU', 88, 92, 32);
      } else {
        // address pitch + head tilt icon
        _txt(c, '${d.addrPitch.round()}°', 70, 50, 36);
        final hc = const Offset(142, 50);
        c.drawCircle(hc, 11, _st(3.5));
        final pa = d.addrPitch.clamp(-60.0, 60.0) * pi / 180; // negative = looking down
        c.drawLine(hc, hc + Offset(cos(pa) * 22, -sin(pa) * 22), _st(4));
        // aim offset
        final ad = d.aimDeg.round();
        final aim = ad == 0 ? 'C0°' : (ad < 0 ? 'L${-ad}°' : 'R$ad°');
        _txt(c, aim, 66, 92, 32);
        final ac = const Offset(142, 92);
        c.drawLine(ac - const Offset(16, 0), ac + const Offset(16, 0), _st(2.5, _g));
        if (ad != 0) {
          final dir = ad < 0 ? -1.0 : 1.0;
          c.drawLine(ac, ac + Offset(dir * 16, 0), _st(5));
          c.drawPath(Path()..moveTo(ac.dx + dir * 24, ac.dy)..lineTo(ac.dx + dir * 12, ac.dy - 8)..lineTo(ac.dx + dir * 12, ac.dy + 8)..close(), Paint()..color = _w);
        }
        _txt(c, '${d.tempo.toStringAsFixed(1)}s', 66, 130, 32);
        _txt(c, 'TEMPO', 142, 130, 15, color: _g);
        _txt(c, 'PEAK ${d.peakDps.round()}°/s', 88, 160, 19);
      }
      out.add(await _raster(rec.endRecording(), panel));
    }
    // ---- 3: WEATHER ----
    rec = ui.PictureRecorder();
    c = _newPanel(rec, 'WEATHER');
    if (!d.wxOk) {
      _txt(c, '--', 88, 90, 48);
    } else {
      _wxIcon(c, const Offset(30, 50), d.wxCode);
      _txt(c, d.wxWord, 112, 50, d.wxWord.length > 5 ? 20 : 24);
      _txt(c, '${d.wxTemp.toStringAsFixed(1)}°C', 56, 88, 28);
      _txt(c, '${d.wxHum.round()}%', 142, 88, 24);
      // compass
      const cc = Offset(36, 140);
      c.drawCircle(cc, 26, _st(3, _g));
      _txt(c, 'N', cc.dx, cc.dy - 17, 11, color: _g);
      final to = (d.wxDir + 180) * pi / 180;
      final dx = sin(to), dy = -cos(to);
      c.drawLine(cc - Offset(dx * 14, dy * 14), cc + Offset(dx * 12, dy * 12), _st(5));
      final tip = cc + Offset(dx * 21, dy * 21);
      final px = -dy, py = dx;
      c.drawPath(Path()..moveTo(tip.dx, tip.dy)..lineTo(cc.dx + dx * 8 + px * 8, cc.dy + dy * 8 + py * 8)..lineTo(cc.dx + dx * 8 - px * 8, cc.dy + dy * 8 - py * 8)..close(), Paint()..color = _w);
      _txt(c, '${d.wxSpeed.toStringAsFixed(1)}m/s', 122, 130, 22);
      _txt(c, d.wxCompass, 122, 156, 20, color: _g);
    }
    out.add(await _raster(rec.endRecording(), panel));
    return out;
  }

  static void _wxIcon(Canvas c, Offset o, int code) {
    final f = Paint()..color = _w;
    if (code == 0) {
      c.drawCircle(o, 9, f);
      for (var i = 0; i < 8; i++) {
        final a = i * pi / 4;
        c.drawLine(o + Offset(cos(a) * 13, sin(a) * 13), o + Offset(cos(a) * 19, sin(a) * 19), _st(3));
      }
    } else if (code >= 51) {
      c.drawOval(Rect.fromCenter(center: o + const Offset(0, -6), width: 36, height: 18), f);
      for (var i = -1; i <= 1; i++) {
        c.drawLine(o + Offset(i * 10.0 - 2, 8), o + Offset(i * 10.0 - 6, 18), _st(3));
      }
    } else {
      c.drawOval(Rect.fromCenter(center: o, width: 38, height: 20), f);
      c.drawCircle(o + const Offset(-5, -8), 8, f);
      c.drawCircle(o + const Offset(6, -6), 6, f);
    }
  }

  static Future<Uint8List> dot() async {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.drawRect(ui.Rect.fromLTWH(0, 0, dotSize * 1.0, dotSize * 1.0),
        ui.Paint()..color = const ui.Color(0xFF000000));
    c.drawCircle(ui.Offset(dotSize / 2, dotSize / 2), dotSize / 2 - 1,
        ui.Paint()..color = const ui.Color(0xFFFFFFFF));
    return _raster(rec.endRecording(), dotSize);
  }

  static final Map<int, Uint8List> _arrowCache = {};

  /// Arrow pointing at screen angle (clockwise from top) = idx*22.5deg.
  static Future<Uint8List> arrow(int idx) async {
    final hit = _arrowCache[idx];
    if (hit != null) return hit;
    const n = arrowSize;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.drawRect(const ui.Rect.fromLTWH(0, 0, 24, 24), ui.Paint()..color = const ui.Color(0xFF000000));
    final r = idx * 22.5 * pi / 180;
    final dx = sin(r), dy = -cos(r);
    const m = n / 2.0;
    final white = ui.Paint()
      ..color = const ui.Color(0xFFFFFFFF)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = ui.StrokeCap.round;
    c.drawLine(ui.Offset(m - dx * 9, m - dy * 9), ui.Offset(m + dx * 4, m + dy * 4), white);
    final px = -dy, py = dx;
    final path = ui.Path()
      ..moveTo(m + dx * 11, m + dy * 11)
      ..lineTo(m + dx * 2 + px * 8, m + dy * 2 + py * 8)
      ..lineTo(m + dx * 2 - px * 8, m + dy * 2 - py * 8)
      ..close();
    c.drawPath(path, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
    final out = await _raster(rec.endRecording(), n);
    _arrowCache[idx] = out;
    return out;
  }
}

class DashData {
  bool holeEnd = false, gameOver = false, imu = false, wxOk = false;
  double headDeg = 0, addrPitch = 0, aimDeg = 0, tempo = 0, peakDps = 0;
  double wxTemp = 0, wxHum = 0, wxSpeed = 0, wxDir = 0;
  int wxCode = 0, par = 4, holeNo = 1, strokes = 0;
  String judgeWord = '', scoreName = '', diffStr = '', wxWord = '', wxCompass = '';
  List<int?> holeStrokes = const [];
  List<int> holePars = const [];
  String key() => '$holeEnd$gameOver$imu$wxOk$headDeg$addrPitch$aimDeg$tempo$peakDps$wxTemp$wxHum$wxSpeed$wxDir'
      '$wxCode$par$holeNo$strokes$judgeWord$scoreName$diffStr$holeStrokes';
}
