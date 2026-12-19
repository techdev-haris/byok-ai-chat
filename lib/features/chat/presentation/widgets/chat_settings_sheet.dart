import 'package:flutter/material.dart';

import '../../../../core/theme/theme.dart';

/// Result returned when the user applies updated per-chat settings.
typedef ChatSettingsResult = ({String? systemPrompt, double temperature});

/// Material 3 modal bottom sheet for editing per-chat System Prompt and
/// sampling Temperature settings.
class ChatSettingsSheet extends StatefulWidget {
  const ChatSettingsSheet({
    super.key,
    this.initialSystemPrompt,
    this.initialTemperature = defaultTemperature,
  });

  static const double defaultTemperature = 0.7;
  static const double minTemperature = 0.0;
  static const double maxTemperature = 2.0;
  static const int temperatureDivisions = 20;

  final String? initialSystemPrompt;
  final double initialTemperature;

  /// Presents [ChatSettingsSheet] as a Material 3 modal bottom sheet and
  /// returns the applied record, or `null` if dismissed.
  static Future<ChatSettingsResult?> show(
    BuildContext context, {
    String? initialSystemPrompt,
    double initialTemperature = defaultTemperature,
  }) {
    return showModalBottomSheet<ChatSettingsResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext sheetContext) {
        return ChatSettingsSheet(
          initialSystemPrompt: initialSystemPrompt,
          initialTemperature: initialTemperature,
        );
      },
    );
  }

  @override
  State<ChatSettingsSheet> createState() => _ChatSettingsSheetState();
}

class _ChatSettingsSheetState extends State<ChatSettingsSheet> {
  static const List<_SystemPromptPreset> _presets = <_SystemPromptPreset>[
    _SystemPromptPreset(
      label: 'Helpful Assistant',
      prompt:
          'You are a helpful, accurate, and thoughtful AI assistant. Provide clear, well-structured answers.',
    ),
    _SystemPromptPreset(
      label: 'Senior Code Reviewer',
      prompt:
          'You are a senior software engineer. Review code critically for bugs, edge cases, performance, and maintainability, and provide concrete idiomatic fixes.',
    ),
    _SystemPromptPreset(
      label: 'Concise Summarizer',
      prompt:
          'You are a concise technical editor. Distill complex topics into crisp bullet points and actionable takeaways without unnecessary fluff.',
    ),
    _SystemPromptPreset(
      label: 'Creative Writer',
      prompt:
          'You are an imaginative writer with a vivid voice. Craft engaging, original prose tailored to the requested tone and audience.',
    ),
  ];

  late final TextEditingController _promptController;
  late double _temperature;

  @override
  void initState() {
    super.initState();
    _promptController = TextEditingController(
      text: widget.initialSystemPrompt ?? '',
    );
    _temperature = _normalizeTemperature(widget.initialTemperature);
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  double _normalizeTemperature(double raw) {
    if (!raw.isFinite) {
      return ChatSettingsSheet.defaultTemperature;
    }
    final double clamped = raw
        .clamp(
          ChatSettingsSheet.minTemperature,
          ChatSettingsSheet.maxTemperature,
        )
        .toDouble();
    return (clamped * 10).round() / 10.0;
  }

  _TemperatureDescriptor _describeTemperature(double value) {
    final int tenths = (value * 10).round();
    if (tenths <= 3) {
      return const _TemperatureDescriptor(
        label: 'Precise',
        description: 'Focused, deterministic, and factual responses',
      );
    }
    if (tenths <= 9) {
      return const _TemperatureDescriptor(
        label: 'Balanced',
        description: 'Natural mix of accuracy and conversational variety',
      );
    }
    if (tenths <= 15) {
      return const _TemperatureDescriptor(
        label: 'Creative',
        description: 'More expressive phrasing and diverse brainstorming',
      );
    }
    return const _TemperatureDescriptor(
      label: 'Experimental',
      description: 'Highly exploratory and unpredictable outputs',
    );
  }

  void _applyPreset(_SystemPromptPreset preset) {
    setState(() {
      _promptController.value = TextEditingValue(
        text: preset.prompt,
        selection: TextSelection.collapsed(offset: preset.prompt.length),
      );
    });
  }

  void _clearPrompt() {
    setState(() {
      _promptController.clear();
    });
  }

  void _resetDefaults() {
    setState(() {
      _promptController.clear();
      _temperature = ChatSettingsSheet.defaultTemperature;
    });
  }

  void _applySettings() {
    final String trimmedPrompt = _promptController.text.trim();
    Navigator.of(context).pop<ChatSettingsResult>((
      systemPrompt: trimmedPrompt.isEmpty ? null : trimmedPrompt,
      temperature: _temperature,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final String currentPrompt = _promptController.text.trim();
    final _TemperatureDescriptor descriptor =
        _describeTemperature(_temperature);

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Chat Settings',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              'Customize instructions and creativity for this conversation.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 18),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'System Prompt',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                TextButton(
                  onPressed: currentPrompt.isEmpty ? null : _clearPrompt,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: const Text('Clear'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _promptController,
              minLines: 3,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText:
                    'Optional instructions that guide the assistant\'s persona, format, or constraints...',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Quick Presets',
              style: theme.textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _presets.map((_SystemPromptPreset preset) {
                final bool isSelected = currentPrompt == preset.prompt;
                return ChoiceChip(
                  label: Text(preset.label),
                  selected: isSelected,
                  onSelected: (_) => _applyPreset(preset),
                );
              }).toList(growable: false),
            ),
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'Temperature',
                              style: theme.textTheme.titleSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${descriptor.label} · ${descriptor.description}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _temperature.toStringAsFixed(1),
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontFamily: 'monospace',
                            color: colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Slider(
                    value: _temperature,
                    min: ChatSettingsSheet.minTemperature,
                    max: ChatSettingsSheet.maxTemperature,
                    divisions: ChatSettingsSheet.temperatureDivisions,
                    label:
                        '${_temperature.toStringAsFixed(1)} (${descriptor.label})',
                    onChanged: (double value) {
                      setState(() {
                        _temperature = _normalizeTemperature(value);
                      });
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Text(
                          '0.0 Precise',
                          style: theme.textTheme.labelSmall,
                        ),
                        Text(
                          '0.7 Balanced',
                          style: theme.textTheme.labelSmall,
                        ),
                        Text(
                          '2.0 Experimental',
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _resetDefaults,
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('Reset Defaults'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _applySettings,
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('Apply'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SystemPromptPreset {
  const _SystemPromptPreset({
    required this.label,
    required this.prompt,
  });

  final String label;
  final String prompt;
}

class _TemperatureDescriptor {
  const _TemperatureDescriptor({
    required this.label,
    required this.description,
  });

  final String label;
  final String description;
}
