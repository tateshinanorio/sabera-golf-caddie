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
  'Sabae Caddie です。\nゴルフで多いミスが、打つ瞬間に顔が上がる「ヘッドアップ」。',
  '距離や風を見ようとすると顔を上げてしまう。\nだから、顔を上げずに見られるキャディを SABERA で作りました。',
  'グラスには、ピンと風の向きを2つのレーダーで表示。\n首を振ると、印も一緒に回ります。',
  'タップで表示を固定できるので、\n狙いを決めてから構えられます。',
  '下を向いて少し止まると自動で構えに。\n打つと、インパクト前後の頭の動きを測って判定します。',
  '上手く打てると、グラスに NICE SHOT のアニメーション。',
  '打った後はダッシュボード。\nヘッドアップ角、構えの傾き、狙いのずれ、テンポ。',
  'Open-Meteo の実際の天気と風も表示。\n出しているのは、実際に測った値だけです。',
  'SDK を改造して、センサーの値を Flutter に流し、\n画像は変わった部分だけ送って遅れを減らしました。',
  '会場では打てないので、簡易ゴルフゲームでのデモです。\nコードは GitHub で公開しています。ありがとうございました。',
];

class _PrompterPageState extends State<PrompterPage> {
  int _i = 0;
  StreamSubscription<GestureType>? _sub;
  bool _entered = false;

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

  Future<void> _send() async {
    if (!_entered) return;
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('台本 ${_i + 1}/${_script.length}')),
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
          Expanded(child: OutlinedButton(onPressed: () => _go(_i - 1), child: const Text('前へ'))),
          const SizedBox(width: 12),
          Expanded(child: FilledButton(onPressed: () => _go(_i + 1), child: const Text('次へ'))),
        ]),
      ),
    );
  }
}
