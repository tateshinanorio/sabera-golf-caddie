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
