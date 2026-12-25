import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:m3x_geofence/m3x_geofence.dart';
import 'package:provider/provider.dart';

import 'pages/settings_page.dart';
import 'pages/stt_page.dart';
import 'pages/tts_page.dart';
import 'services/runtime_policy.dart';
import 'speech_engine.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final engine = SpeechEngine();
  unawaited(engine.start());
  runApp(
    ChangeNotifierProvider<SpeechEngine>.value(
      value: engine,
      child: const SpeechApp(),
    ),
  );
}

/// Root Material 3 Expressive application widget for Speech Services.
class SpeechApp extends StatefulWidget {
  const SpeechApp({super.key});

  @override
  State<SpeechApp> createState() => _SpeechAppState();
}

class _SpeechAppState extends State<SpeechApp> with WidgetsBindingObserver {
  int _selectedTab = 0;

  static const List<Widget> _pages = <Widget>[
    SttPage(),
    TtsPage(),
    SettingsPage(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(context.read<SpeechEngine>().refreshCapabilities());
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = context.watch<SpeechEngine>();

    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        return MaterialApp(
          title: engine.appStarted
              ? engine.dict.value('app_title')
              : 'Speech Services',
          debugShowCheckedModeBanner: false,
          themeMode: engine.themeMode,
          theme: M3xTheme.buildTheme(
            brightness: Brightness.light,
            seedColor: const Color(0xFF00796B),
            dynamicScheme: lightDynamic,
          ),
          darkTheme: M3xTheme.buildTheme(
            brightness: Brightness.dark,
            seedColor: const Color(0xFF00796B),
            dynamicScheme: darkDynamic,
          ),
          home: StartupCrossFadeShell(
            appStarted: engine.appStarted,
            child: !engine.appStarted
                ? const SizedBox.shrink()
                : M3xGeofenceGuard(
                    enabled: engine.appStarted,
                    config: buildRuntimeGeofenceConfig(engine),
                    child: AdaptiveNavScaffold(
                      selectedIndex: _selectedTab,
                      onDestinationSelected: (idx) {
                        setState(() {
                          _selectedTab = idx;
                        });
                      },
                      destinations: [
                        AdaptiveNavDestination(
                          icon: Icons.mic_none_rounded,
                          selectedIcon: Icons.mic_rounded,
                          label: engine.dict.value('tab_stt'),
                        ),
                        AdaptiveNavDestination(
                          icon: Icons.record_voice_over_outlined,
                          selectedIcon: Icons.record_voice_over_rounded,
                          label: engine.dict.value('tab_tts'),
                        ),
                        AdaptiveNavDestination(
                          icon: Icons.settings_outlined,
                          selectedIcon: Icons.settings_rounded,
                          label: engine.dict.value('tab_settings'),
                        ),
                      ],
                      body: IndexedStack(
                        index: _selectedTab,
                        children: _pages,
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
