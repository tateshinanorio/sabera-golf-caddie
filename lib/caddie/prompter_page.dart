import 'dart:async';

import 'package:flutter/material.dart';

import '../src/glasses_sdk.dart';

/// Pitch script on the glasses, using the SDK's official Teleprompter page.
/// Glass single tap = next block, double tap = previous, hold = back to the top.
class PrompterPage extends StatefulWidget {
  const PrompterPage({super.key});

  @override
  State<PrompterPage> createState() => _PrompterPageState();
}

const _script = <String>[
  'Sabae Caddie です。\nスマートグラスで、ゴルフというスポーツの分野に挑戦しました。',
  'ゴルフで多いミスが、打つ瞬間に顔が上がる「ヘッドアップ」。\n距離や風を確かめようとして、つい顔を上げてしまいます。',
  'スマホや腕時計では、見るたびに視線と姿勢が崩れます。',
  'グラスなら、顔を上げずに情報が目の前に出て、両手はクラブのまま。\nしかも、頭の向きと動きそのものを測れます。',
  'グラスには、ピンと風の向きを2つのレーダーで表示。\n首を振ると印も一緒に回り、タップで固定できます。',
  '下を向いて少し止まると自動で構えに。\n打つと、インパクト前後の頭の動きを測って判定します。',
  '上手く打てると、グラスに NICE SHOT のアニメーション。',
  '打った後はダッシュボード。\nヘッドアップ角、構えの傾き、狙いのずれ、テンポ、実際の天気と風。\n出しているのは、実際に測った値だけです。',
  'SABERA は眼鏡の街・鯖江のグラス。\n丈夫なつくりだから、体を動かすスポーツの場でも使えます。',
  '今日は会場で打てないので簡易ゴルフゲームでのデモですが、\nコードは GitHub で公開しています。ありがとうございました。',
];

class _PrompterPageState extends State<PrompterPage> {
  int _i = 0;
  StreamSubscription<GestureType>? _sub;
  bool _entered = false;
  // Full-script mode: the official teleprompter scrolls the whole script itself.
  bool _full = false;
  bool _running = false;
  Timer? _clock;
  int _sec = 0;

  @override
  void initState() {
    super.initState();
    _sub = GlassesSdk.instance.gestureEvents.listen(_onGesture, onError: (_) {});
    _enter();
  }

  Future<void> _enter() async {
    try {
      await GlassesSdk.instance.enterTeleprompterPage();
      // Text sent right after entering the page is dropped by the glasses: wait.
      await Future.delayed(const Duration(milliseconds: 800));
      _entered = true;
      await _send();
    } catch (_) {}
  }

  Future<void> _startFull() async {
    _clock?.cancel();
    _sec = 0;
    try {
      await GlassesSdk.instance.sendTeleprompterContent(_script.join('\n\n'));
      await Future.delayed(const Duration(milliseconds: 300));
      await GlassesSdk.instance.sendTeleprompterStatus('STARTED');
      await GlassesSdk.instance.sendTeleprompterTime('00:00');
    } catch (_) {}
    _running = true;
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_running) return;
      _sec++;
      final t = '${(_sec ~/ 60).toString().padLeft(2, '0')}:${(_sec % 60).toString().padLeft(2, '0')}';
      GlassesSdk.instance.sendTeleprompterTime(t).catchError((_) {});
      if (mounted) setState(() {});
    });
    if (mounted) setState(() {});
  }

  Future<void> _toggleRun() async {
    _running = !_running;
    try {
      await GlassesSdk.instance.sendTeleprompterStatus(_running ? 'STARTED' : 'PAUSED');
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _setFull(bool v) async {
    _full = v;
    _clock?.cancel();
    _running = false;
    if (v) {
      await _startFull();
    } else {
      try {
        await GlassesSdk.instance.sendTeleprompterStatus('READY');
      } catch (_) {}
      await _send();
    }
    if (mounted) setState(() {});
  }

  Future<void> _send() async {
    if (!_entered || _full) return;
    final text = '${_i + 1}/${_script.length}\n${_script[_i]}';
    try {
      await GlassesSdk.instance.sendTeleprompterContent(text);
    } catch (_) {}
  }

  void _go(int i) {
    setState(() => _i = i.clamp(0, _script.length - 1));
    _send();
  }

  void _onGesture(GestureType g) {
    if (_full) {
      if (g == GestureType.singleTap) _toggleRun();
      if (g == GestureType.hold) _startFull();
      return;
    }
    switch (g) {
      case GestureType.singleTap:
        _go(_i + 1);
        break;
      case GestureType.doubleTap:
        _go(_i - 1);
        break;
      case GestureType.hold:
        _go(0);
        break;
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _clock?.cancel();
    // Leave the glasses clean for the Caddie radar: stop scrolling and clear the script.
    GlassesSdk.instance.sendTeleprompterStatus('READY').catchError((_) {});
    GlassesSdk.instance.sendTeleprompterContent(' ').catchError((_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_full ? '台本（全文） ${(_sec ~/ 60)}:${(_sec % 60).toString().padLeft(2, '0')}' : '台本 ${_i + 1}/${_script.length}'),
        actions: [
          const Text('全文'),
          Switch(value: _full, onChanged: (v) => _setFull(v)),
        ],
      ),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _script.length,
        itemBuilder: (_, k) => Card(
          color: k == _i ? Theme.of(context).colorScheme.primaryContainer : null,
          child: ListTile(
            title: Text(_script[k]),
            leading: Text('${k + 1}'),
            onTap: () => _go(k),
          ),
        ),
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          if (_full) ...[
            Expanded(child: OutlinedButton(onPressed: _startFull, child: const Text('最初から'))),
            const SizedBox(width: 12),
            Expanded(child: FilledButton(onPressed: _toggleRun, child: Text(_running ? '一時停止' : '再開'))),
          ] else ...[
            Expanded(child: OutlinedButton(onPressed: () => _go(_i - 1), child: const Text('前へ'))),
            const SizedBox(width: 12),
            Expanded(child: FilledButton(onPressed: () => _go(_i + 1), child: const Text('次へ'))),
          ],
        ]),
      ),
    );
  }
}
