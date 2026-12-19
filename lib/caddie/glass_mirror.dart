import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;

import '../src/glasses_sdk.dart';

/// DEBUG-ONLY mirror of the glasses canvas images (writes PNG to app files dir).
class GlassMirror {
  static const _dir = '/data/user/0/jp.jig.sabera.app.sample.flutter/files';
  static final Map<int, (int, int, int, int, Uint8List)> _imgs = {};
  static Timer? _t;

  static Future<void> send(int id, int x, int y, int w, int h, Uint8List bytes) {
    final f = GlassesSdk.instance.sendCanvasImage(id: id, x: x, y: y, w: w, h: h, bytes: bytes);
    if (kDebugMode) {
      _imgs[id] = (x, y, w, h, bytes);
      _sched();
    }
    return f;
  }

  static Future<void> remove(int id) {
    final f = GlassesSdk.instance.removeCanvasImage(id);
    if (kDebugMode) {
      _imgs.remove(id);
      _sched();
    }
    return f;
  }

  static Future<void> close() {
    final f = GlassesSdk.instance.closeCanvas();
    if (kDebugMode) {
      _imgs.clear();
      _sched();
    }
    return f;
  }

  static void _sched() {
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 300), _write);
  }

  static Future<void> _write() async {
    try {
      const W = 576, H = 360;
      final out = Uint8List(W * H * 4);
      for (var i = 3; i < out.length; i += 4) {
        out[i] = 255;
      }
      for (final id in _imgs.keys.toList()..sort()) {
        final (x, y, w, h, b) = _imgs[id]!;
        for (var j = 0; j < h; j++) {
          for (var i = 0; i < w; i++) {
            final px = x + i, py = y + j;
            if (px < 0 || py < 0 || px >= W || py >= H) continue;
            final k = j * w + i;
            if (k >= b.length) continue;
            final v = b[k];
            final o = (py * W + px) * 4;
            // additive-ish: glass is transparent-on-black, so max-blend
            final r = (v * 0.35).round(), g = v, bl = (v * 0.55).round();
            if (g >= out[o + 1]) {
              out[o] = r;
              out[o + 1] = g;
              out[o + 2] = bl;
            }
          }
        }
      }
      final c = Completer<ui.Image>();
      ui.decodeImageFromPixels(out, W, H, ui.PixelFormat.rgba8888, c.complete);
      final img = await c.future;
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;
      final bytes = data.buffer.asUint8List();
      await File('$_dir/glass_mirror.png').writeAsBytes(bytes, flush: true);
      final ms = DateTime.now().millisecondsSinceEpoch;
      await File('$_dir/glass_${_imgs.length}img_$ms.png').writeAsBytes(bytes, flush: true);
      final l = Directory(_dir).listSync().whereType<File>().where((f) => RegExp(r'glass_\d+img_').hasMatch(f.path)).toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      while (l.length > 20) {
        l.removeAt(0).deleteSync();
      }
    } catch (_) {}
  }
}
