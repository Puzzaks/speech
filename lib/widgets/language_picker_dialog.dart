import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';

/// Descriptor for an entry in [SearchableLanguagePickerDialog].
class LanguagePickerEntry {
  final String value;
  final String title;
  final String subtitle;
  final String group;
  final IconData? trailingIcon;
  final String? trailingTooltip;
  final VoidCallback? onTrailingAction;

  const LanguagePickerEntry({
    required this.value,
    required this.title,
    this.subtitle = '',
    this.group = 'Other',
    this.trailingIcon,
    this.trailingTooltip,
    this.onTrailingAction,
  });
}

/// Searchable, grouped Material 3 modal dialog for selecting STT/TTS languages.
class SearchableLanguagePickerDialog extends StatefulWidget {
  final String title;
  final String searchHint;
  final String noResultsText;
  final String closeLabel;
  final String clearTooltip;
  final String currentValue;
  final LanguagePickerEntry? autoEntry;
  final List<LanguagePickerEntry> entries;
  final List<String> groupOrder;

  const SearchableLanguagePickerDialog({
    super.key,
    required this.title,
    required this.currentValue,
    required this.entries,
    this.autoEntry,
    this.searchHint = 'Search language or locale code...',
    this.noResultsText = 'No matching languages found.',
    this.closeLabel = 'Close',
    this.clearTooltip = 'Clear',
    this.groupOrder = const <String>[
      'Installed / Offline Ready',
      'TinyASR Neural Packs',
      'Downloadable / Network',
    ],
  });

  static Future<String?> show({
    required BuildContext context,
    required String title,
    required String currentValue,
    required List<LanguagePickerEntry> entries,
    LanguagePickerEntry? autoEntry,
    String searchHint = 'Search language or locale code...',
    String noResultsText = 'No matching languages found.',
    String closeLabel = 'Close',
    String clearTooltip = 'Clear',
    List<String> groupOrder = const <String>[
      'Installed / Offline Ready',
      'TinyASR Neural Packs',
      'Downloadable / Network',
    ],
  }) {
    return showDialog<String>(
      context: context,
      builder: (dialogCtx) => SearchableLanguagePickerDialog(
        title: title,
        currentValue: currentValue,
        entries: entries,
        autoEntry: autoEntry,
        searchHint: searchHint,
        noResultsText: noResultsText,
        closeLabel: closeLabel,
        clearTooltip: clearTooltip,
        groupOrder: groupOrder,
      ),
    );
  }

  @override
  State<SearchableLanguagePickerDialog> createState() =>
      _SearchableLanguagePickerDialogState();
}

class _SearchableLanguagePickerDialogState
    extends State<SearchableLanguagePickerDialog> {
  late final TextEditingController _searchCtrl;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matches(LanguagePickerEntry entry) {
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return entry.title.toLowerCase().contains(q) ||
        entry.subtitle.toLowerCase().contains(q) ||
        entry.value.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.entries.where(_matches).toList();
    final Map<String, List<LanguagePickerEntry>> grouped =
        <String, List<LanguagePickerEntry>>{};
    for (final entry in filtered) {
      grouped.putIfAbsent(entry.group, () => <LanguagePickerEntry>[]).add(entry);
    }

    final orderedGroups = <String>[
      ...widget.groupOrder.where((g) => grouped.containsKey(g)),
      ...grouped.keys.where((g) => !widget.groupOrder.contains(g)),
    ];

    final showAuto = widget.autoEntry != null && _matches(widget.autoEntry!);
    final mediaSize = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final availableWidth = (mediaSize.width - 64).clamp(240.0, 400.0);
    final availableHeight =
        (mediaSize.height - viewInsets.bottom - 220).clamp(120.0, 460.0);

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(0, 4, 0, 16),
      title: Text(widget.title),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: availableWidth,
          maxWidth: availableWidth,
          maxHeight: availableHeight,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (val) => setState(() => _query = val.trim()),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: widget.searchHint,
                  isDense: true,
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          tooltip: widget.clearTooltip,
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  border: const OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(18)),
                  ),
                ),
              ),
            ),
            Flexible(
              child: (filtered.isEmpty && !showAuto)
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          widget.noResultsText,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                      ),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        if (showAuto)
                          CardGroup(
                            children: [
                              CardContents.halfTap(
                                title: widget.autoEntry!.title,
                                subtitle: widget.autoEntry!.subtitle,
                                selected:
                                    widget.currentValue == widget.autoEntry!.value,
                                action: () => Navigator.of(context)
                                    .pop(widget.autoEntry!.value),
                              ),
                            ],
                          ),
                        for (final groupName in orderedGroups) ...[
                          Category.settings(
                            title: '$groupName (${grouped[groupName]!.length})',
                            context: context,
                          ),
                          CardGroup(
                            children: grouped[groupName]!.map((entry) {
                              final tile = CardContents.halfTap(
                                title: entry.title,
                                subtitle: entry.subtitle,
                                selected: widget.currentValue == entry.value,
                                action: () =>
                                    Navigator.of(context).pop(entry.value),
                              );
                              if (entry.onTrailingAction == null) {
                                return tile;
                              }
                              return Row(
                                children: [
                                  Expanded(child: tile),
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: IconButton(
                                      tooltip: entry.trailingTooltip,
                                      icon: Icon(
                                        entry.trailingIcon ??
                                            Icons.download_for_offline_rounded,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                      onPressed: entry.onTrailingAction,
                                    ),
                                  ),
                                ],
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.closeLabel),
        ),
      ],
    );
  }
}
