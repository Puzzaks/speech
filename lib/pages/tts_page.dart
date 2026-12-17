import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';

import '../models/speech_models.dart';
import '../speech_engine.dart';
import '../widgets/language_picker_dialog.dart';

/// Tab 2 — TTS: Pronunciation Tester, Speed/Pitch Sliders, Searchable TTS
/// Language Picker, and Selectable Voices with direct Play/Audition buttons.
class TtsPage extends StatefulWidget {
  const TtsPage({super.key});

  @override
  State<TtsPage> createState() => _TtsPageState();
}

class _TtsPageState extends State<TtsPage> {
  late final TextEditingController _ttsController;
  bool _showAllVoices = false;
  bool _showNetworkAndAliasVoices = false;

  static const List<({String labelKey, String text})> _ttsSamples = [
    (
      labelKey: 'tts_sample_greeting',
      text: 'Hello! Speech Services is ready for offline voice synthesis.',
    ),
    (
      labelKey: 'tts_sample_numbers',
      text: 'One, two, three, four, five — testing pacing and clarity.',
    ),
    (
      labelKey: 'tts_sample_weather',
      text: 'Today looks clear with a light breeze and twenty-two degrees.',
    ),
  ];

  void _onTtsTextChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    _ttsController = TextEditingController(
      text: 'Testing Speech Services, one two three!',
    )..addListener(_onTtsTextChanged);
  }

  @override
  void dispose() {
    _ttsController.removeListener(_onTtsTextChanged);
    _ttsController.dispose();
    super.dispose();
  }

  String _formatVoiceTitle(TtsVoiceInfo voice) {
    final lowerName = voice.name.toLowerCase();
    var cleaned = lowerName;
    for (final suffix in const ['-local', '-network', '-language']) {
      if (cleaned.endsWith(suffix)) {
        cleaned = cleaned.substring(0, cleaned.length - suffix.length);
        break;
      }
    }
    String variant = '';
    final xIdx = cleaned.indexOf('-x-');
    if (xIdx != -1 && xIdx + 3 < cleaned.length) {
      variant = cleaned.substring(xIdx + 3);
    } else {
      final normalizedLocale =
          voice.localeTag.toLowerCase().replaceAll('_', '-');
      if (cleaned != normalizedLocale && cleaned.contains('-')) {
        final tail = cleaned.split('-').last;
        if (tail.isNotEmpty && tail != voice.language.toLowerCase()) {
          variant = tail;
        }
      }
    }
    if (variant.isNotEmpty) {
      return '${voice.displayName} · $variant';
    }
    return voice.displayName;
  }

  @override
  Widget build(BuildContext context) {
    final engine = context.watch<SpeechEngine>();
    final dict = engine.dict;
    final caps = engine.capabilities;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final bool hasText = _ttsController.text.trim().isNotEmpty;
    final bool canSpeak = !caps.ttsInitFailed && hasText;
    final bool hasError =
        engine.lastError != null && engine.lastError!.isNotEmpty;

    final allVoices = _showNetworkAndAliasVoices
        ? engine.availableTtsVoicesForSelection
        : engine.offlinePrimaryTtsVoices;
    final hiddenExtraCount = engine.hiddenNetworkAndAliasVoiceCount;
    final visibleVoices = (_showAllVoices || allVoices.length <= 6)
        ? allVoices
        : allVoices.take(6).toList();

    return SliverPageScaffold(
      title: dict.value('tab_tts'),
      maxContentWidth: 820,
      actions: [
        IconButton(
          tooltip: dict.value('btn_refresh'),
          icon: const Icon(Icons.refresh_rounded),
          onPressed: () => engine.refreshCapabilities(),
        ),
      ],
      children: [
        if (caps.ttsInitFailed || hasError) ...[
          CardGroup(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      color: scheme.error,
                      size: 22,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (caps.ttsInitFailed)
                            Text(
                              dict.value('tts_init_failed'),
                              style: textTheme.bodyMedium?.copyWith(
                                color: scheme.error,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          if (caps.ttsInitFailed && hasError)
                            const SizedBox(height: 4),
                          if (hasError)
                            Text(
                              engine.lastError!,
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.error,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        Category.settings(
          title: dict.value('tts_tester_header'),
          context: context,
        ),
        CardGroup(
          children: [
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _ttsController,
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: dict.value('tts_input_label'),
                      hintText: dict.value('tts_input_hint'),
                      helperText: hasText ? null : dict.value('tts_empty_hint'),
                      border: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(16)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _ttsSamples.map((sample) {
                      return ActionChip(
                        avatar:
                            const Icon(Icons.auto_awesome_rounded, size: 16),
                        label: Text(dict.value(sample.labelKey)),
                        onPressed: caps.ttsInitFailed
                            ? null
                            : () {
                                _ttsController.text = sample.text;
                                engine.speak(sample.text);
                              },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: canSpeak
                              ? () => engine.speak(_ttsController.text)
                              : null,
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(dict.value('btn_speak')),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.tonalIcon(
                        onPressed: engine.isSpeaking
                            ? () => engine.stopSpeaking()
                            : null,
                        icon: const Icon(Icons.stop_rounded),
                        label: Text(dict.value('btn_stop')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            CardContents.slider(
              title: dict.value('settings_tts_rate'),
              subtitle: '${engine.ttsRate.toStringAsFixed(2)}x',
              value: engine.ttsRate,
              min: 0.5,
              max: 2.0,
              divisions: 15,
              onChanged: (v) => engine.setTtsRate(v),
            ),
            CardContents.slider(
              title: dict.value('settings_tts_pitch'),
              subtitle: '${engine.ttsPitch.toStringAsFixed(2)}x',
              value: engine.ttsPitch,
              min: 0.6,
              max: 1.6,
              divisions: 10,
              onChanged: (v) => engine.setTtsPitch(v),
            ),
          ],
        ),
        Category.settings(
          title: dict.value('settings_tts_lang'),
          context: context,
        ),
        CardGroup(
          children: [
            CardContents.tap(
              title: dict.value('settings_tts_lang'),
              subtitle: engine.selectedTtsDisplayLabel,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${engine.availableTtsLanguages.length}',
                    style: textTheme.labelLarge?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.search_rounded),
                ],
              ),
              action: () => _openSearchableTtsPicker(context, engine),
            ),
          ],
        ),
        Category.settings(
          title: '${dict.value('tts_voices_header')} (${allVoices.length})',
          context: context,
        ),
        if (hiddenExtraCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                selected: _showNetworkAndAliasVoices,
                avatar: Icon(
                  _showNetworkAndAliasVoices
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_outlined,
                  size: 16,
                ),
                label: Text(
                  '${dict.value('tts_show_network_voices')} (+$hiddenExtraCount)',
                ),
                onSelected: (val) => setState(() {
                  _showNetworkAndAliasVoices = val;
                  _showAllVoices = false;
                }),
              ),
            ),
          ),
        CardGroup(
          children: [
            CardContents.halfTap(
              title: 'Automatic (Best Offline Voice)',
              subtitle: 'Uses highest-quality offline voice for active language',
              selected: engine.selectedTtsVoiceName.isEmpty,
              action: () => engine.setTtsVoiceName(''),
            ),
            if (allVoices.isEmpty)
              CardContents.static(
                title: dict.value('tts_voices_empty'),
                subtitle: dict.value('btn_install_tts_data_sub'),
              )
            else
              ...visibleVoices.map(
                (voice) => _buildVoiceRow(
                  context,
                  engine,
                  voice,
                  scheme,
                  textTheme,
                ),
              ),
            if (allVoices.length > 6)
              CardContents.tap(
                title: _showAllVoices
                    ? 'Show fewer voices'
                    : 'Show all ${allVoices.length} voices',
                subtitle: _showAllVoices
                    ? 'Collapse list to top 6 voices'
                    : '${allVoices.length - 6} more voice variants available',
                trailing: Icon(
                  _showAllVoices
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
                action: () => setState(() => _showAllVoices = !_showAllVoices),
              ),
          ],
        ),
        Category.settings(
          title: dict.value('models_system_actions_header'),
          context: context,
        ),
        CardGroup(
          children: [
            CardContents.doubleTap(
              title: dict.value('btn_install_tts_data'),
              subtitle: dict.value('btn_install_tts_data_sub'),
              icon: Icons.tune_rounded,
              secondTooltip: dict.value('btn_open_tts_settings'),
              action: () async {
                final ok = await engine.openSystemTtsInstall();
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(dict.value('common_open_settings_failed')),
                    ),
                  );
                }
              },
              secondAction: () async {
                final ok = await engine.openSystemTtsSettings();
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(dict.value('common_open_settings_failed')),
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildVoiceRow(
    BuildContext context,
    SpeechEngine engine,
    TtsVoiceInfo voice,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final bool isSelected = engine.selectedTtsVoiceName == voice.name;
    final bool isPreviewing =
        engine.isSpeaking && engine.previewingVoiceName == voice.name;

    return InkWell(
      onTap: () {
        HapticFeedback.lightImpact();
        engine.setTtsVoiceName(voice.name);
      },
      child: Padding(
        padding: const EdgeInsets.only(left: 20, right: 12, top: 10, bottom: 10),
        child: Row(
          children: [
            Icon(
              isSelected
                  ? Icons.check_circle_rounded
                  : (voice.isOffline
                      ? Icons.offline_pin_outlined
                      : Icons.cloud_outlined),
              color: isSelected
                  ? scheme.primary
                  : (voice.isOffline
                      ? scheme.onSurfaceVariant
                      : scheme.outline),
              size: 22,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _formatVoiceTitle(voice),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${voice.name} • '
                    '${voice.isOffline ? 'Offline' : 'Network'} • Q${voice.quality}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: isPreviewing
                  ? engine.dict.value('btn_stop')
                  : engine.dict.value('tts_audition_tooltip'),
              onPressed: () {
                HapticFeedback.lightImpact();
                if (isPreviewing) {
                  engine.stopSpeaking();
                } else {
                  engine.previewVoice(voice);
                }
              },
              icon: Icon(
                isPreviewing ? Icons.stop_rounded : Icons.play_arrow_rounded,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSearchableTtsPicker(
    BuildContext context,
    SpeechEngine engine,
  ) async {
    final entries = engine.availableTtsLanguages.map((lang) {
      final group = lang.isOfflineReady
          ? 'Installed / Offline Ready'
          : 'Downloadable / Network';
      final mode = lang.isOfflineReady ? 'Offline ready' : 'Network voice';
      return LanguagePickerEntry(
        value: lang.tag,
        title: '${lang.displayName} (${lang.tag})',
        subtitle: '$mode • ${lang.voiceCount} voice(s)',
        group: group,
      );
    }).toList();

    final picked = await SearchableLanguagePickerDialog.show(
      context: context,
      title: engine.dict.value('settings_tts_lang'),
      currentValue: engine.selectedTtsLocale,
      autoEntry: LanguagePickerEntry(
        value: 'auto',
        title: engine.dict.value('locale_auto'),
        subtitle: 'Follows device OS language (fallback to English)',
      ),
      entries: entries,
      searchHint: engine.dict.value('picker_search_hint'),
      noResultsText: engine.dict.value('picker_no_results'),
      closeLabel: engine.dict.value('common_close'),
      clearTooltip: engine.dict.value('common_clear'),
    );
    if (picked != null) {
      setState(() => _showAllVoices = false);
      await engine.setTtsLocale(picked);
    }
  }
}
