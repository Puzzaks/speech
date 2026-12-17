import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';

import '../speech_engine.dart';

/// Tab 3 — Settings: Theme & App Language, Behavior, PAIOS & M3x Mesh,
/// and Logs & Diagnostics.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _testingPaios = false;

  List<OptionPickerItem<String>> _sttBackendOptions(Dictionary dict) => [
        OptionPickerItem(
          value: 'auto',
          title: dict.value('settings_stt_backend_auto'),
        ),
        OptionPickerItem(
          value: 'tiny_asr',
          title: dict.value('settings_stt_backend_tiny_asr'),
        ),
        OptionPickerItem(
          value: 'on_device',
          title: dict.value('settings_stt_backend_on_device'),
        ),
        OptionPickerItem(
          value: 'default',
          title: dict.value('settings_stt_backend_default'),
        ),
        OptionPickerItem(
          value: 'online',
          title: dict.value('settings_stt_backend_online'),
        ),
      ];

  List<OptionPickerItem<String>> _vadOptions(Dictionary dict) => [
        OptionPickerItem(
          value: 'low',
          title: dict.value('settings_vad_low'),
        ),
        OptionPickerItem(
          value: 'balanced',
          title: dict.value('settings_vad_balanced'),
        ),
        OptionPickerItem(
          value: 'high',
          title: dict.value('settings_vad_high'),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final engine = context.watch<SpeechEngine>();
    final dict = engine.dict;
    final caps = engine.capabilities;
    final scheme = Theme.of(context).colorScheme;

    return SliverPageScaffold(
      title: dict.value('tab_settings'),
      maxContentWidth: 820,
      children: [
        SettingsBentoHeader(
          appName: dict.value('app_title'),
          subtitle: dict.value('app_subtitle'),
          versionDisplay: M3x.versionDisplay.isNotEmpty
              ? M3x.versionDisplay
              : '1.0.0',
          connectedModulesCount: M3x.dependencies.isNotEmpty
              ? M3x.dependencies.length
              : 4,
          icon: Icons.graphic_eq_rounded,
        ),
        Category.settings(
          title: dict.value('settings_general'),
          context: context,
        ),
        CardGroup(
          children: [
            CardContents.doubleTap(
              title: dict.value('settings_app_lang'),
              subtitle: dict.currentLanguageName,
              icon: Icons.restore_rounded,
              secondTooltip: 'Reset to system language',
              action: () => _openAppLanguagePicker(context, engine),
              secondAction: () => engine.resetAppLanguage(),
            ),
            ThemeModeSwitchCard(
              mode: engine.themeMode,
              onChanged: (mode) => engine.setThemeMode(mode),
              margin: EdgeInsets.zero,
            ),
          ],
        ),
        Category.settings(
          title: dict.value('settings_behavior'),
          context: context,
        ),
        CardGroup(
          children: [
            CardContents.turn(
              title: dict.value('toggle_auto_echo'),
              subtitle: dict.value('toggle_auto_echo_sub'),
              value: engine.autoEcho,
              action: () => engine.setAutoEcho(!engine.autoEcho),
              switcher: (v) => engine.setAutoEcho(v),
            ),
            CardContents.turn(
              title: dict.value('toggle_ask_paios'),
              subtitle: dict.value('toggle_ask_paios_sub'),
              value: engine.askPaiosOnSpeech,
              action: () => engine.setAskPaiosOnSpeech(!engine.askPaiosOnSpeech),
              switcher: (v) => engine.setAskPaiosOnSpeech(v),
            ),
            CardContents.turn(
              title: dict.value('settings_fallback_en'),
              subtitle: dict.value('settings_fallback_en_sub'),
              value: engine.fallbackToEnglish,
              action: () =>
                  engine.setFallbackToEnglish(!engine.fallbackToEnglish),
              switcher: (v) => engine.setFallbackToEnglish(v),
            ),
            CardContents.tap(
              title: dict.value('settings_stt_backend_title'),
              subtitle: _labelForSttBackend(dict, engine.sttBackendMode),
              trailing: const Icon(Icons.chevron_right_rounded),
              action: () async {
                final picked = await OptionPickerDialog.show<String>(
                  context: context,
                  title: dict.value('settings_stt_backend_title'),
                  options: _sttBackendOptions(dict),
                  currentValue: engine.sttBackendMode,
                );
                if (picked != null) {
                  engine.setSttBackendMode(picked);
                }
              },
            ),
            CardContents.tap(
              title: dict.value('settings_vad'),
              subtitle:
                  '${_labelForVad(dict, engine.vadSensitivity)} • ${dict.value('settings_vad_subtitle')}',
              trailing: const Icon(Icons.chevron_right_rounded),
              action: () async {
                final picked = await OptionPickerDialog.show<String>(
                  context: context,
                  title: dict.value('settings_vad'),
                  options: _vadOptions(dict),
                  currentValue: engine.vadSensitivity,
                );
                if (picked != null) {
                  await engine.setVadSensitivity(picked);
                }
              },
            ),
          ],
        ),
        Category.settings(
          title: dict.value('settings_paios'),
          context: context,
        ),
        CardGroup(
          children: [
            CardContents.tapIcon(
              title: dict.value('btn_open_paios'),
              subtitle: caps.paiosInstalled
                  ? 'Launch PAIOS (${SpeechEngine.paiosPackageId})'
                  : dict.value('settings_paios_not_installed'),
              icon: Icons.psychology_rounded,
              color: caps.paiosInstalled
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
              colorBG: caps.paiosInstalled
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHighest,
              action: () async {
                if (!caps.paiosInstalled) return;
                final ok = await engine.openPaios();
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(dict.value('common_open_settings_failed')),
                    ),
                  );
                }
              },
              trailing: caps.paiosInstalled
                  ? const Icon(Icons.open_in_new_rounded, size: 20)
                  : null,
            ),
            CardContents.tapIcon(
              title: dict.value('btn_test_paios'),
              subtitle: engine.paiosStatusMessage.isNotEmpty
                  ? engine.paiosStatusMessage
                  : 'Ping PAIOS over M3x Mesh ContentProvider',
              icon: Icons.hub_rounded,
              color: scheme.onSecondaryContainer,
              colorBG: scheme.secondaryContainer,
              trailing: _testingPaios
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        strokeCap: StrokeCap.round,
                      ),
                    )
                  : null,
              action: () async {
                if (_testingPaios) return;
                setState(() => _testingPaios = true);
                try {
                  await engine.testPaiosConnection();
                } finally {
                  if (mounted) {
                    setState(() => _testingPaios = false);
                  }
                }
              },
            ),
            CardContents.static(
              title: 'Local Mesh Tools (${engine.mesh.localRegistry.tools.length})',
              subtitle: engine.mesh.localRegistry.tools
                  .map((t) => t.name)
                  .join(', '),
            ),
            CardContents.tapIcon(
              title: dict.value('settings_diagnostics'),
              subtitle: '${engine.logger.logs.length} log entries',
              icon: Icons.terminal_rounded,
              color: scheme.onTertiaryContainer,
              colorBG: scheme.tertiaryContainer,
              action: () => _openDiagnosticsSheet(context),
            ),
          ],
        ),
      ],
    );
  }

  String _labelForSttBackend(Dictionary dict, String code) {
    for (final opt in _sttBackendOptions(dict)) {
      if (opt.value == code) return opt.title;
    }
    return code;
  }

  String _labelForVad(Dictionary dict, String code) {
    for (final opt in _vadOptions(dict)) {
      if (opt.value == code) return opt.title;
    }
    return code;
  }

  Future<void> _openAppLanguagePicker(
    BuildContext context,
    SpeechEngine engine,
  ) async {
    final options = engine.dict.languages.whereType<Map>().map((lang) {
      final id = (lang['id'] ?? 'en').toString();
      final origin = (lang['origin'] ?? lang['name'] ?? id).toString();
      final name = (lang['name'] ?? id).toString();
      return OptionPickerItem<String>(
        value: id,
        title: origin,
        subtitle: name == origin ? '' : name,
      );
    }).toList();

    final picked = await OptionPickerDialog.show<String>(
      context: context,
      title: engine.dict.value('settings_app_lang'),
      options: options,
      currentValue: engine.dict.locale,
    );
    if (picked != null) {
      await engine.setAppLanguage(picked);
    }
  }

  String _formatDiagnosticsForClipboard(SpeechEngine engine) {
    final buf = StringBuffer();
    if (engine.sttTraceLog.isNotEmpty) {
      buf.writeln('=== STT Trace ===');
      buf.writeln(engine.sttTraceLog.join(' -> '));
      buf.writeln();
    }
    buf.writeln('=== Event Logs ===');
    for (final entry in engine.logger.logs) {
      final time = entry['time'];
      final ts = time is int
          ? DateTime.fromMillisecondsSinceEpoch(time).toIso8601String()
          : time?.toString() ?? '';
      final thread = entry['thread'] ?? '';
      final type = entry['type'] ?? '';
      final message = entry['message'] ?? '';
      final count = entry['count'];
      final countSuffix = (count is int && count > 1) ? ' (x$count)' : '';
      buf.writeln('[$ts] [$type] $thread: $message$countSuffix');
    }
    return buf.toString().trim();
  }

  void _openDiagnosticsSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        return Consumer<SpeechEngine>(
          builder: (ctx, liveEngine, _) {
            final dict = liveEngine.dict;
            final scheme = Theme.of(ctx).colorScheme;
            final textTheme = Theme.of(ctx).textTheme;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.75,
              minChildSize: 0.4,
              maxChildSize: 0.95,
              builder: (_, scrollCtrl) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            dict.value('settings_diagnostics'),
                            style: textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: dict.value('common_copy'),
                          icon: const Icon(Icons.copy_rounded),
                          onPressed: () async {
                            final text =
                                _formatDiagnosticsForClipboard(liveEngine);
                            await Clipboard.setData(ClipboardData(text: text));
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(dict.value('common_copied')),
                                ),
                              );
                            }
                          },
                        ),
                        IconButton(
                          tooltip: dict.value('common_close'),
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.of(sheetCtx).pop(),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: scrollCtrl,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  dict.value('settings_diagnostics_trace'),
                                  style: textTheme.labelLarge?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerLowest,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: scheme.outlineVariant,
                                    ),
                                  ),
                                  child: Text(
                                    liveEngine.sttTraceLog.isNotEmpty
                                        ? liveEngine.sttTraceLog.join(' → ')
                                        : '—',
                                    style: textTheme.bodySmall?.copyWith(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          LogViewerList(logs: liveEngine.logger.logs),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
