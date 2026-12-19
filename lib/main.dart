import 'package:flutter/material.dart';

import 'caddie/caddie_page.dart';
import 'caddie/prompter_page.dart';
import 'command_page.dart';
import 'scan_page.dart';
import 'src/glasses_sdk.dart';

void main() {
  runApp(const GlassesSdkSampleApp());
}

class GlassesSdkSampleApp extends StatelessWidget {
  const GlassesSdkSampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Glasses SDK Flutter Sample',
      theme: ThemeData(
        colorSchemeSeed: Colors.blue,
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<GlassConnectionState>(
      stream: GlassesSdk.instance.connectionState,
      initialData: GlassConnectionState.disconnected,
      builder: (context, snapshot) {
        final state = snapshot.data ?? GlassConnectionState.disconnected;
        final page = state.connected
            ? CommandPage(connection: state)
            : const ScanPage();
        return Stack(children: [
          page,
          Positioned(
            right: 16,
            bottom: 160,
            child: FloatingActionButton.extended(
              heroTag: 'prompter',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const PrompterPage()),
              ),
              icon: const Icon(Icons.record_voice_over),
              label: const Text('台本'),
            ),
          ),
          Positioned(
            right: 16,
            bottom: 90,
            child: FloatingActionButton.extended(
              heroTag: 'caddie',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const CaddiePage()),
              ),
              icon: const Icon(Icons.golf_course),
              label: const Text('Caddie'),
            ),
          ),
        ]);
      },
    );
  }
}
