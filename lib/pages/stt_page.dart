import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';

import '../models/speech_models.dart';
import '../speech_engine.dart';
import '../widgets/language_picker_dialog.dart';

/// Tab 1 — STT: Live Speech-to-Text Preview, PAIOS Voice Loopback,
/// Searchable STT Language Picker, and Offline Speech Packs Manager.
class SttPage extends StatelessWidget {
  const SttPage({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = context.watch<SpeechEngine>();
    final dict = engine.dict;
    final caps = engine.capabilities;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SliverPageScaffold(
      title: dict.value('tab_stt'),
      maxContentWidth: 820,
      actions: [
        IconButton(
          tooltip: dict.value('btn_refresh'),
          icon: const Icon(Icons.refresh_rounded),
          onPressed: () async {
            await engine.modelManager.scanInstalledPacks();
            await engine.refreshCapabilities();
          },
        ),
      ],
      children: [
        _buildStatusStrip(context, engine, scheme, textTheme),
        if (!caps.micPermissionGranted) ...[
          const SizedBox(height: 8),
          CardGroup(
            children: [
              if (engine.micPermissionDeniedPermanently)
                CardContents.tapIcon(
                  title: dict.value('stt_open_app_settings'),
                  subtitle: dict.value('stt_mic_permanently_denied'),
                  icon: Icons.settings_rounded,
                  color: scheme.onErrorContainer,
                  colorBG: scheme.errorContainer,
                  trailing: const Icon(Icons.open_in_new_rounded, size: 20),
                  action: () async {
                    final opened = await engine.openAppSettings();
                    if (!opened && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            dict.value('common_open_settings_failed'),
                          ),
                        ),
                      );
                    }
                  },
                )
              else
                CardContents.tapIcon(
                  title: dict.value('btn_grant_mic'),
                  subtitle: dict.value('status_missing_perm'),
                  icon: Icons.mic_none_rounded,
                  color: scheme.onErrorContainer,
                  colorBG: scheme.errorContainer,
                  action: () => engine.requestMicPermission(),
                ),
            ],
          ),
        ],
        if (!caps.hasMicrophone) ...[
          const SizedBox(height: 8),
          CardGroup(
            children: [
              CardContents.static(
                title: dict.value('cap_mic'),
                subtitle: dict.value('stt_no_microphone'),
                trailing: Icon(Icons.mic_off_rounded, color: scheme.error),
              ),
            ],
          ),
        ] else if (!caps.sttAvailable && !engine.hasTinyAsrForActiveLocale) ...[
          const SizedBox(height: 8),
          CardGroup(
            children: [
              CardContents.static(
                title: dict.value('status_unavailable'),
                subtitle: dict.value('stt_unavailable_notice'),
                trailing: Icon(
                  Icons.warning_amber_rounded,
                  color: scheme.error,
                ),
              ),
            ],
          ),
        ],
        Category.settings(
          title: dict.value('stt_preview_header'),
          context: context,
        ),
        _buildLiveSttCard(context, engine, scheme, textTheme),
        const SizedBox(height: 8),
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
            if (engine.finalTranscript.isNotEmpty)
              CardContents.tapIcon(
                title: dict.value('btn_echo_last'),
                subtitle: '"${engine.finalTranscript}"',
                icon: Icons.record_voice_over_rounded,
                color: scheme.onSecondaryContainer,
                colorBG: scheme.secondaryContainer,
                action: () => engine.echoLastTranscript(),
              ),
          ],
        ),
        if (engine.askPaiosOnSpeech ||
            engine.paiosReply.isNotEmpty ||
            engine.isQueryingPaios ||
            engine.paiosError != null) ...[
          Category.settings(
            title: dict.value('paios_reply_header'),
            context: context,
          ),
          _buildPaiosReplyCard(context, engine, scheme, textTheme),
        ],
        Category.settings(
          title: dict.value('stt_language_header'),
          context: context,
        ),
        _buildSttLanguageSection(context, engine, scheme, textTheme),
        Category.settings(
          title: dict.value('models_tinyasr_header'),
          context: context,
        ),
        CardGroup(
          children: [
            CardContents.tapIcon(
              title: dict.value('btn_download_offline_stt'),
              subtitle: dict.value('btn_download_offline_stt_sub'),
              icon: Icons.system_update_alt_rounded,
              color: scheme.onPrimaryContainer,
              colorBG: scheme.primaryContainer,
              action: () async {
                final ok = await engine.openSystemSttSettings();
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(dict.value('common_open_settings_failed')),
                    ),
                  );
                }
              },
              trailing: const Icon(Icons.open_in_new_rounded, size: 20),
            ),
            CardContents.static(
              title: dict.value('tinyasr_section_title'),
              subtitle: caps.tinyAsrNativeReady
                  ? dict.value('tinyasr_section_subtitle_ready')
                  : dict.value('tinyasr_section_subtitle_unavailable'),
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: engine.isSileroVadReady
                      ? scheme.primaryContainer
                      : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  engine.isSileroVadReady
                      ? dict.value('tinyasr_vad_silero_active')
                      : dict.value('tinyasr_vad_energy_active'),
                  style: textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: engine.isSileroVadReady
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            ...engine.modelManager.packs
                .map((pack) => _buildTinyAsrTile(context, engine, pack, scheme)),
            CardContents.static(
              title: 'TinyASR Storage',
              subtitle: engine.modelManager.modelsDirPath.isNotEmpty
                  ? engine.modelManager.modelsDirPath
                  : 'filesDir/models/tinyasr',
              trailing: Text(
                PuzzakFormatters.formatBytes(
                  engine.modelManager.totalDownloadedBytes,
                ),
                style: textTheme.labelLarge?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        TextPart.info(
          title: dict.value('models_tinyasr_footer'),
          subtitle: caps.paiosInstalled ? dict.value('btn_open_paios') : '',
          action: caps.paiosInstalled ? () => engine.openPaios() : () {},
          context: context,
        ),
      ],
    );
  }

  Widget _buildStatusStrip(
    BuildContext context,
    SpeechEngine engine,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final caps = engine.capabilities;
    final dict = engine.dict;
    final String paiosLabel;
    final bool paiosPositive;
    if (caps.paiosInstalled) {
      paiosLabel = engine.paiosLastPingOnline == true
          ? 'PAIOS Online'
          : 'PAIOS Installed';
      paiosPositive = true;
    } else if (engine.mesh.isSimulationMode) {
      paiosLabel = 'PAIOS Simulated';
      paiosPositive = true;
    } else {
      paiosLabel = 'PAIOS Missing';
      paiosPositive = false;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _CompactStatusChip(
            icon: Icons.mic_rounded,
            label: caps.micPermissionGranted
                ? '${dict.value('cap_mic')}: ${dict.value('status_granted')}'
                : '${dict.value('cap_mic')}: ${dict.value('status_missing_perm')}',
            positive: caps.micPermissionGranted,
            onTap: () => engine.requestMicPermission(),
          ),
          _CompactStatusChip(
            icon: Icons.offline_bolt_rounded,
            label: caps.onDeviceSttAvailable
                ? 'On-Device STT (${engine.availableSttPacks.length})'
                : 'System STT (${engine.availableSttPacks.length})',
            positive: caps.onDeviceSttAvailable || caps.sttAvailable,
            onTap: () => engine.refreshCapabilities(),
          ),
          _CompactStatusChip(
            icon: Icons.hub_rounded,
            label: paiosLabel,
            positive: paiosPositive,
            onTap: () => engine.testPaiosConnection(),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveSttCard(
    BuildContext context,
    SpeechEngine engine,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final dict = engine.dict;
    final caps = engine.capabilities;
    final bool hasPartial = engine.livePartialText.isNotEmpty;
    final bool hasFinal = engine.finalTranscript.isNotEmpty;
    final bool isOfflineEngine =
        engine.isUsingTinyAsr || engine.isUsingOnDeviceStt;
    final bool canListen = caps.hasMicrophone &&
        (caps.sttAvailable || engine.hasTinyAsrForActiveLocale);

    return CardGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: isOfflineEngine
                      ? scheme.primaryContainer.withValues(alpha: 0.65)
                      : scheme.secondaryContainer.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          engine.isUsingTinyAsr
                              ? Icons.memory_rounded
                              : (isOfflineEngine
                                  ? Icons.offline_bolt_rounded
                                  : Icons.cloud_queue_rounded),
                          size: 16,
                          color: isOfflineEngine
                              ? scheme.onPrimaryContainer
                              : scheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            engine.activeSttEngineLabel,
                            style: textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: isOfflineEngine
                                  ? scheme.onPrimaryContainer
                                  : scheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      engine.lastActiveEngineInfo != null
                          ? '${engine.activeSttEngineDetails} · ${engine.lastActiveEngineInfo}'
                          : engine.activeSttEngineDetails,
                      style: textTheme.bodySmall?.copyWith(
                        color: isOfflineEngine
                            ? scheme.onPrimaryContainer.withValues(alpha: 0.85)
                            : scheme.onSecondaryContainer
                                .withValues(alpha: 0.85),
                      ),
                    ),
                    if (engine.sttFallbackNotice != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        engine.sttFallbackNotice!,
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSecondaryContainer,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  SizedBox(
                    width: 68,
                    height: 68,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 68,
                          height: 68,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              begin: 0.0,
                              end: engine.isListening
                                  ? engine.normalizedRmsLevel
                                  : 0.0,
                            ),
                            duration: const Duration(milliseconds: 120),
                            curve: Curves.easeOut,
                            builder: (context, rmsValue, _) =>
                                CircularProgressIndicator(
                              value: rmsValue,
                              strokeWidth: 5,
                              strokeCap: StrokeCap.round,
                              backgroundColor: scheme.surfaceContainerHighest,
                              color: engine.isListening
                                  ? scheme.primary
                                  : scheme.outlineVariant,
                            ),
                          ),
                        ),
                        IconButton.filled(
                          tooltip: engine.isListening
                              ? dict.value('stt_stop_tooltip')
                              : dict.value('stt_start_tooltip'),
                          onPressed: engine.isListening
                              ? () => engine.stopListening()
                              : (canListen && !engine.isTranscribing
                                  ? () => engine.startListening()
                                  : null),
                          style: IconButton.styleFrom(
                            backgroundColor: engine.isListening
                                ? scheme.errorContainer
                                : scheme.primaryContainer,
                            foregroundColor: engine.isListening
                                ? scheme.onErrorContainer
                                : scheme.onPrimaryContainer,
                            fixedSize: const Size(52, 52),
                          ),
                          icon: Icon(
                            engine.isListening
                                ? Icons.stop_rounded
                                : Icons.mic_rounded,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (engine.isTranscribing)
                          Row(
                            children: [
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  strokeCap: StrokeCap.round,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  dict.value('stt_transcribing'),
                                  style: textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ],
                          )
                        else
                          Text(
                            engine.isListening
                                ? dict.value('listening_hint')
                                : dict.value('idle_hint'),
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        const SizedBox(height: 4),
                        Text(
                          'Active STT: ${engine.effectiveSttLocale}'
                          '${engine.isListening ? ' • RMS ${engine.micRmsDb.toStringAsFixed(1)} dB' : ''}',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (engine.isListening) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () => engine.cancelListening(),
                      child: Text(dict.value('btn_cancel')),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasPartial
                          ? dict.value('partial_label')
                          : dict.value('final_label'),
                      style: textTheme.labelSmall?.copyWith(
                        color: hasPartial
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (hasPartial)
                      Text(
                        engine.livePartialText,
                        style: textTheme.bodyLarge?.copyWith(
                          fontStyle: FontStyle.italic,
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else if (hasFinal)
                      Text(
                        engine.finalTranscript,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      )
                    else
                      Text(
                        '—',
                        style: textTheme.bodyLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (engine.lastError != null && engine.lastError!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  engine.lastError!,
                  style: textTheme.bodySmall?.copyWith(color: scheme.error),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPaiosReplyCard(
    BuildContext context,
    SpeechEngine engine,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final dict = engine.dict;
    return CardGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.psychology_rounded,
                    color: scheme.primary,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      engine.paiosStatusMessage.isNotEmpty
                          ? engine.paiosStatusMessage
                          : dict.value('cap_paios_mesh'),
                      style: textTheme.labelLarge?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (engine.isQueryingPaios)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        strokeCap: StrokeCap.round,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (engine.finalTranscript.isNotEmpty) ...[
                Text(
                  'You: "${engine.finalTranscript}"',
                  style: textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              if (engine.isQueryingPaios)
                Text(
                  dict.value('paios_waiting'),
                  style: textTheme.bodyLarge,
                )
              else if (engine.paiosReply.isNotEmpty)
                Text(
                  engine.paiosReply,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                )
              else if (engine.paiosError != null)
                Text(
                  engine.paiosError!,
                  style: textTheme.bodyMedium?.copyWith(color: scheme.error),
                )
              else
                Text(
                  dict.value('paios_empty'),
                  style: textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              if (engine.paiosReply.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => engine.speak(engine.paiosReply),
                      icon: const Icon(Icons.volume_up_rounded, size: 18),
                      label: Text(dict.value('btn_replay_tts')),
                    ),
                    if (engine.finalTranscript.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: engine.isQueryingPaios
                            ? null
                            : () => engine
                                .askPaiosForReply(engine.finalTranscript),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: Text(dict.value('btn_test_paios')),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSttLanguageSection(
    BuildContext context,
    SpeechEngine engine,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final packs = engine.availableSttPacks;
    final quickPacks = packs.take(5).toList();
    final bool selectedIsHidden = engine.selectedSttLocale != 'auto' &&
        !quickPacks.any((p) => p.tag == engine.selectedSttLocale);
    final selectedPack = engine.selectedSttPack;
    final bool canDownloadSelected = engine.supportsNativeSttModelDownload &&
        selectedPack != null &&
        !selectedPack.isInstalledOffline &&
        selectedPack.hasSystemPack;

    return CardGroup(
      children: [
        CardContents.tap(
          title: engine.dict.value('settings_stt_lang'),
          subtitle: engine.selectedSttDisplayLabel,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${packs.length}',
                style: textTheme.labelLarge?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.search_rounded),
            ],
          ),
          action: () => _openSearchableSttPicker(context, engine),
        ),
        if (canDownloadSelected)
          CardContents.tapIcon(
            title: 'Download Offline Pack (${selectedPack.tag})',
            subtitle: engine.sttModelDownloadStatus ??
                'Trigger Android on-device speech model download',
            icon: Icons.download_for_offline_rounded,
            color: scheme.onPrimaryContainer,
            colorBG: scheme.primaryContainer,
            action: () => engine.triggerSttModelDownload(selectedPack.tag),
            trailing: engine.downloadingSttLocale == selectedPack.tag
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      strokeCap: StrokeCap.round,
                    ),
                  )
                : const Icon(Icons.download_rounded),
          )
        else if (engine.sttModelDownloadStatus != null)
          CardContents.static(
            title: 'System Model Download',
            subtitle: engine.sttModelDownloadStatus!,
          ),
        if (packs.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text(engine.dict.value('locale_auto')),
                  selected: engine.selectedSttLocale == 'auto',
                  onSelected: (_) => engine.setSttLocale('auto'),
                ),
                ...quickPacks.map((pack) {
                  return ChoiceChip(
                    label: Text(pack.tag),
                    selected: engine.selectedSttLocale == pack.tag,
                    onSelected: (_) => engine.setSttLocale(pack.tag),
                  );
                }),
                if (selectedIsHidden)
                  ChoiceChip(
                    label: Text(engine.selectedSttLocale),
                    selected: true,
                    onSelected: (_) => _openSearchableSttPicker(context, engine),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _openSearchableSttPicker(
    BuildContext context,
    SpeechEngine engine,
  ) async {
    final entries = engine.availableSttPacks.map((pack) {
      final String group;
      if (pack.isInstalledOffline) {
        group = 'Installed / Offline Ready';
      } else if (pack.hasTinyAsrPack) {
        group = 'TinyASR Neural Packs';
      } else {
        group = 'Downloadable / Network';
      }
      final flags = <String>[
        if (pack.isInstalledOffline) 'Offline Ready',
        if (pack.hasSystemPack) 'Android STT',
        if (pack.hasTinyAsrPack) 'TinyASR',
      ];
      final bool canDownload = engine.supportsNativeSttModelDownload &&
          !pack.isInstalledOffline &&
          pack.hasSystemPack;
      return LanguagePickerEntry(
        value: pack.tag,
        title: '${pack.displayName} (${pack.tag})',
        subtitle: flags.join(' • '),
        group: group,
        trailingIcon: canDownload ? Icons.download_for_offline_rounded : null,
        trailingTooltip: canDownload ? 'Download Pack' : null,
        onTrailingAction: canDownload
            ? () {
                engine.triggerSttModelDownload(pack.tag);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Requested offline STT model download for ${pack.tag}',
                    ),
                  ),
                );
              }
            : null,
      );
    }).toList();

    final picked = await SearchableLanguagePickerDialog.show(
      context: context,
      title: engine.dict.value('settings_stt_lang'),
      currentValue: engine.selectedSttLocale,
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
      await engine.setSttLocale(picked);
    }
  }

  Widget _buildTinyAsrTile(
    BuildContext context,
    SpeechEngine engine,
    TinyAsrModelPack pack,
    ColorScheme scheme,
  ) {
    final dict = engine.dict;

    if (pack.isDownloading) {
      final int pct = pack.downloadProgress >= 0
          ? (pack.downloadProgress * 100).round()
          : 0;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CardContents.progress(
            title: pack.title,
            subtitle: pack.filename,
            subsubtitle: pack.downloadProgress >= 0 ? '$pct%' : 'Downloading...',
            progress: pack.downloadProgress,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => engine.modelManager.cancelDownload(pack.id),
                icon: const Icon(Icons.close_rounded, size: 18),
                label: Text(dict.value('btn_cancel')),
              ),
            ),
          ),
        ],
      );
    }

    if (pack.isDownloaded) {
      final sizeStr = PuzzakFormatters.formatBytes(pack.localSizeBytes);
      return CardContents.doubleTap(
        title: pack.title,
        subtitle: '$sizeStr • Verified on disk (${pack.filename})',
        icon: Icons.delete_outline_rounded,
        secondTooltip: dict.value('common_delete'),
        action: () {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${pack.title} ($sizeStr) ready offline')),
          );
        },
        secondAction: () => _confirmDeleteTinyAsrPack(
          context,
          engine,
          pack,
          sizeStr,
        ),
      );
    }

    final expectedSize = PuzzakFormatters.formatBytes(pack.expectedSizeBytes);
    final subtitle = pack.errorMessage != null
        ? 'Error: ${pack.errorMessage}'
        : '$expectedSize • ${pack.description}';

    return CardContents.tapIcon(
      title: pack.title,
      subtitle: subtitle,
      icon: pack.errorMessage != null
          ? Icons.error_outline_rounded
          : Icons.download_rounded,
      color: pack.errorMessage != null
          ? scheme.onErrorContainer
          : scheme.onSecondaryContainer,
      colorBG: pack.errorMessage != null
          ? scheme.errorContainer
          : scheme.secondaryContainer,
      action: () => engine.modelManager.downloadPack(pack.id),
      trailing: FilledButton.tonal(
        onPressed: () => engine.modelManager.downloadPack(pack.id),
        child: Text(dict.value('btn_download')),
      ),
    );
  }

  Future<void> _confirmDeleteTinyAsrPack(
    BuildContext context,
    SpeechEngine engine,
    TinyAsrModelPack pack,
    String sizeStr,
  ) async {
    final dict = engine.dict;
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(dict.value('tinyasr_delete_title')),
        content: Text(
          '${dict.value('tinyasr_delete_confirm')}\n\n${pack.title} ($sizeStr)',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(dict.value('common_cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(dict.value('common_delete')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await engine.deleteTinyAsrPack(pack.id);
    }
  }
}

class _CompactStatusChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool positive;
  final VoidCallback onTap;

  const _CompactStatusChip({
    required this.icon,
    required this.label,
    required this.positive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ActionChip(
      avatar: Icon(
        icon,
        size: 16,
        color: positive ? scheme.primary : scheme.error,
      ),
      label: Text(label),
      onPressed: onTap,
    );
  }
}
