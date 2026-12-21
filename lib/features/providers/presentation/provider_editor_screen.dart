import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database.dart';
import '../../../core/models/models.dart';
import '../../../core/network/network.dart';
import '../../../core/storage/storage.dart';
import '../../../core/theme/theme.dart';
import '../domain/provider_preset.dart';
import '../domain/providers_controller.dart';
import 'model_fetcher_screen.dart';
import 'widgets/connection_status_banner.dart';

/// Material 3 screen for creating or editing an [AiProvider] configuration,
/// testing connectivity with live credentials, and saving securely.
class ProviderEditorScreen extends ConsumerStatefulWidget {
  const ProviderEditorScreen({
    super.key,
    this.existingProvider,
    this.initialPreset,
  });

  final ProviderWithModels? existingProvider;
  final ProviderPreset? initialPreset;

  @override
  ConsumerState<ProviderEditorScreen> createState() =>
      _ProviderEditorScreenState();
}

class _ProviderEditorScreenState extends ConsumerState<ProviderEditorScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _baseUrlController;
  late final TextEditingController _apiKeyController;
  late final TextEditingController _initialModelController;

  late ApiFormat _selectedFormat;
  ProviderPreset? _selectedPreset;
  late bool _isDefault;
  bool _obscureApiKey = true;
  bool _clearStoredApiKey = false;
  bool _isTesting = false;
  bool _isSaving = false;
  ConnectionTestResult? _testResult;
  String? _errorMessage;
  CancelToken? _testCancelToken;

  bool get _isEditing => widget.existingProvider != null;

  bool get _hasExistingStoredKey => widget.existingProvider?.hasApiKey ?? false;

  @override
  void initState() {
    super.initState();
    final ProviderWithModels? existing = widget.existingProvider;
    final ProviderPreset? preset = existing == null ? widget.initialPreset : null;

    if (existing != null) {
      _nameController = TextEditingController(text: existing.provider.name);
      _baseUrlController = TextEditingController(
        text: existing.provider.baseUrl,
      );
      _selectedFormat = existing.provider.apiFormat;
      _isDefault = existing.provider.isDefault;
    } else if (preset != null) {
      _selectedPreset = preset;
      _nameController = TextEditingController(
        text: preset.isCustomTemplate ? '' : preset.name,
      );
      _baseUrlController = TextEditingController(
        text: preset.isCustomTemplate ? '' : preset.baseUrl,
      );
      _selectedFormat = preset.apiFormat;
      _isDefault = false;
    } else {
      _nameController = TextEditingController();
      _baseUrlController = TextEditingController();
      _selectedFormat = ApiFormat.openaiCompatible;
      _isDefault = false;
    }

    _apiKeyController = TextEditingController();
    _initialModelController = TextEditingController();
  }

  @override
  void dispose() {
    _testCancelToken?.cancel('Provider editor disposed');
    _nameController.dispose();
    _baseUrlController.dispose();
    _apiKeyController.dispose();
    _initialModelController.dispose();
    super.dispose();
  }

  void _applyPreset(ProviderPreset preset) {
    setState(() {
      _selectedPreset = preset;
      if (preset.isCustomTemplate) {
        _nameController.clear();
        _baseUrlController.clear();
      } else {
        _nameController.text = preset.name;
        _baseUrlController.text = preset.baseUrl;
      }
      _selectedFormat = preset.apiFormat;
      _testResult = null;
      _errorMessage = null;
    });
  }

  void _onFormatChanged(ApiFormat nextFormat) {
    if (nextFormat == _selectedFormat) {
      return;
    }

    setState(() {
      _selectedFormat = nextFormat;
      if (_selectedPreset != null &&
          !_selectedPreset!.isCustomTemplate &&
          _selectedPreset!.apiFormat != nextFormat) {
        _selectedPreset = null;
      }

      if (!_isEditing && !(_selectedPreset?.isCustomTemplate ?? false)) {
        final String currentUrl = _normalizeUrl(_baseUrlController.text);
        final bool isEmptyOrFormatDefault = currentUrl.isEmpty ||
            ApiFormat.values.any(
              (ApiFormat format) =>
                  _normalizeUrl(format.defaultBaseUrl) == currentUrl,
            );
        if (isEmptyOrFormatDefault) {
          _baseUrlController.text = nextFormat.defaultBaseUrl;
        }
      }

      _testResult = null;
      _errorMessage = null;
    });
  }

  Future<void> _testConnection() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    _testCancelToken?.cancel('Superseded by newer connection test');
    final CancelToken cancelToken = CancelToken();
    _testCancelToken = cancelToken;

    setState(() {
      _isTesting = true;
      _errorMessage = null;
      _testResult = null;
    });

    final AiProvider candidate = _buildTransientProvider();
    final String enteredApiKey = _apiKeyController.text.trim();
    final String? apiKeyOverride =
        !_clearStoredApiKey && enteredApiKey.isNotEmpty ? enteredApiKey : null;

    ConnectionTestResult? result;
    try {
      result = await ref
          .read(providersControllerProvider.notifier)
          .testConnection(
            provider: candidate,
            apiKeyOverride: apiKeyOverride,
            cancelToken: cancelToken,
          );
    } on AiClientException catch (error) {
      if (!error.isCancelled) {
        result = ConnectionTestResult(
          isSuccess: false,
          message: error.message,
          statusCode: error.statusCode,
        );
      }
    } on SecureStorageException catch (error) {
      result = ConnectionTestResult(
        isSuccess: false,
        message: error.message,
      );
    } on AppDatabaseException catch (error) {
      result = ConnectionTestResult(
        isSuccess: false,
        message: error.message,
      );
    } catch (_) {
      result = const ConnectionTestResult(
        isSuccess: false,
        message: 'Connection test failed unexpectedly. Please try again.',
      );
    }

    if (!mounted || !identical(_testCancelToken, cancelToken)) {
      return;
    }

    setState(() {
      _isTesting = false;
      if (result != null) {
        _testResult = result;
      }
    });
  }

  Future<void> _saveProvider({required bool openModelFetcher}) async {
    FocusScope.of(context).unfocus();
    if (_isSaving) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    _testCancelToken?.cancel('Saving provider');

    setState(() {
      _isSaving = true;
      _isTesting = false;
      _errorMessage = null;
    });

    final String name = _nameController.text.trim();
    final String baseUrl = _normalizeUrl(_baseUrlController.text);
    final String enteredApiKey = _apiKeyController.text.trim();
    final ProvidersController notifier =
        ref.read(providersControllerProvider.notifier);

    try {
      final AiProvider saved;
      final ProviderWithModels? existing = widget.existingProvider;
      if (existing != null) {
        saved = await notifier.updateProvider(
          provider: existing.provider.copyWith(
            name: name,
            baseUrl: baseUrl,
            apiFormat: _selectedFormat,
            isDefault: _isDefault,
          ),
          newApiKey: !_clearStoredApiKey && enteredApiKey.isNotEmpty
              ? enteredApiKey
              : null,
          clearApiKey: _clearStoredApiKey,
        );
      } else {
        saved = await notifier.createProvider(
          name: name,
          baseUrl: baseUrl,
          apiFormat: _selectedFormat,
          apiKey: enteredApiKey.isEmpty ? null : enteredApiKey,
          isDefault: _isDefault,
        );
        final String modelId = _initialModelController.text.trim();
        final Set<String> initialModelIds = <String>{
          if (_selectedPreset != null)
            ..._selectedPreset!.initialModelIds,
          if (modelId.isNotEmpty) modelId,
        };
        for (final String initialModelId in initialModelIds) {
          await notifier.addCustomModel(
            providerId: saved.id,
            modelId: initialModelId,
          );
        }
      }

      if (!mounted) {
        return;
      }

      final String confirmationMessage = _isEditing
          ? 'Saved changes to "${saved.name}".'
          : 'Added provider "${saved.name}".';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(confirmationMessage)));

      if (openModelFetcher) {
        await Navigator.of(context).pushReplacement<void, void>(
          MaterialPageRoute<void>(
            builder: (BuildContext context) => ModelFetcherScreen(
              providerId: saved.id,
              autoFetchOnOpen: true,
            ),
          ),
        );
      } else {
        Navigator.of(context).pop<void>();
      }
    } on AiClientException catch (error) {
      _handleSaveError(error.message);
    } on AppDatabaseException catch (error) {
      _handleSaveError(error.message);
    } on SecureStorageException catch (error) {
      _handleSaveError(error.message);
    } on ArgumentError catch (error) {
      _handleSaveError(
        error.message?.toString() ?? 'Please verify all provider fields.',
      );
    } catch (_) {
      _handleSaveError('Unable to save provider. Please try again.');
    }
  }

  void _handleSaveError(String message) {
    if (!mounted) {
      return;
    }
    setState(() {
      _isSaving = false;
      _errorMessage = message;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  AiProvider _buildTransientProvider() {
    final DateTime now = DateTime.now();
    final AiProvider? existing = widget.existingProvider?.provider;
    final String effectiveKeyRef =
        existing != null && !_clearStoredApiKey ? existing.apiKeyRef : '';

    return AiProvider(
      id: existing?.id ?? 'transient-provider-test',
      name: _nameController.text.trim(),
      baseUrl: _normalizeUrl(_baseUrlController.text),
      apiFormat: _selectedFormat,
      apiKeyRef: effectiveKeyRef,
      isDefault: _isDefault,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );
  }

  String? _validateName(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Provider name is required.';
    }
    return null;
  }

  String? _validateBaseUrl(String? value) {
    final String trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) {
      return 'Base URL is required.';
    }
    if (trimmed.contains(RegExp(r'\s'))) {
      return 'Base URL cannot contain spaces.';
    }
    final Uri? uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return 'Enter a valid http:// or https:// URL with a host.';
    }
    return null;
  }

  String? _validateApiKey(String? value) {
    if (value == null || value.isEmpty) {
      return null;
    }
    if (value.contains('\n') || value.contains('\r')) {
      return 'API key cannot contain line breaks.';
    }
    return null;
  }

  String? _validateInitialModelId(String? value) {
    if (value == null || value.isEmpty) {
      return null;
    }
    if (value.contains('\n') || value.contains('\r')) {
      return 'Model ID cannot contain line breaks.';
    }
    return null;
  }

  String _normalizeUrl(String value) {
    return value.trim().replaceAll(RegExp(r'/+$'), '');
  }

  String _apiKeyHintForFormat(ApiFormat format) {
    return switch (format) {
      ApiFormat.openaiCompatible => 'sk-... (optional for local gateways)',
      ApiFormat.openaiResponses => 'sk-...',
      ApiFormat.gemini => 'AIza...',
      ApiFormat.anthropic => 'sk-ant-...',
    };
  }

  IconData _presetIcon(ProviderPreset preset) {
    return switch (preset.id) {
      'openrouter' => Icons.alt_route_outlined,
      'agentrouter' => Icons.router_outlined,
      'gemini' => Icons.auto_awesome_outlined,
      'anthropic' => Icons.psychology_outlined,
      'openai' => Icons.bolt_outlined,
      'custom' => Icons.tune_outlined,
      _ => Icons.dns_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;
    final String? maskedExistingKey = widget.existingProvider?.maskedApiKey;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Provider' : 'Add Provider'),
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: <Widget>[
              if (!_isEditing) ...<Widget>[
                Text(
                  'Quick Presets',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      for (int index = 0;
                          index < ProviderPresets.all.length;
                          index++) ...<Widget>[
                        if (index > 0) const SizedBox(width: 8),
                        ChoiceChip(
                          avatar: Icon(
                            _presetIcon(ProviderPresets.all[index]),
                            size: 16,
                          ),
                          label: Text(ProviderPresets.all[index].name),
                          selected: _selectedPreset?.id ==
                              ProviderPresets.all[index].id,
                          onSelected: _isSaving
                              ? null
                              : (bool selected) {
                                  if (selected) {
                                    _applyPreset(ProviderPresets.all[index]);
                                  }
                                },
                        ),
                      ],
                    ],
                  ),
                ),
                if (_selectedPreset != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    _selectedPreset!.description,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 20),
              ],
              if (_errorMessage != null) ...<Widget>[
                _InlineErrorBanner(
                  message: _errorMessage!,
                  onDismiss: () {
                    setState(() {
                      _errorMessage = null;
                    });
                  },
                ),
                const SizedBox(height: 16),
              ],
              TextFormField(
                controller: _nameController,
                enabled: !_isSaving,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                validator: _validateName,
                onChanged: (_) {
                  if (_errorMessage != null) {
                    setState(() => _errorMessage = null);
                  }
                },
                decoration: const InputDecoration(
                  labelText: 'Provider Name',
                  hintText: 'e.g. OpenAI, OpenRouter, Ollama',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'API Format',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              _ApiFormatSelector(
                selectedFormat: _selectedFormat,
                enabled: !_isSaving,
                onChanged: _onFormatChanged,
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _baseUrlController,
                enabled: !_isSaving,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                validator: _validateBaseUrl,
                onChanged: (_) {
                  if (_testResult != null || _errorMessage != null) {
                    setState(() {
                      _testResult = null;
                      _errorMessage = null;
                    });
                  }
                },
                decoration: InputDecoration(
                  labelText: 'Base URL',
                  hintText: _selectedFormat.defaultBaseUrl,
                  helperText:
                      'Must start with http:// or https:// (trailing slash optional).',
                  prefixIcon: const Icon(Icons.language_outlined),
                ),
              ),
              const SizedBox(height: 20),
              if (_isEditing &&
                  _hasExistingStoredKey &&
                  maskedExistingKey != null) ...<Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.lock_outline,
                        size: 16,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Current key stored securely: $maskedExistingKey',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface,
                            fontFamily: 'monospace',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              TextFormField(
                controller: _apiKeyController,
                enabled: !_isSaving && !_clearStoredApiKey,
                obscureText: _obscureApiKey,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.visiblePassword,
                textInputAction:
                    _isEditing ? TextInputAction.done : TextInputAction.next,
                validator: _validateApiKey,
                onChanged: (_) {
                  if (_testResult != null || _errorMessage != null) {
                    setState(() {
                      _testResult = null;
                      _errorMessage = null;
                    });
                  }
                },
                decoration: InputDecoration(
                  labelText: _isEditing ? 'API Key (Optional Replace)' : 'API Key',
                  hintText: _clearStoredApiKey
                      ? 'Stored key will be removed on save'
                      : (_isEditing && _hasExistingStoredKey)
                          ? 'Stored securely (leave blank to keep existing)'
                          : (_selectedPreset?.apiKeyHint ??
                              _apiKeyHintForFormat(_selectedFormat)),
                  helperText: _clearStoredApiKey
                      ? 'The existing key will be deleted from secure storage.'
                      : 'Encrypted locally via Keychain/Keystore and never stored in SQLite.',
                  helperMaxLines: 2,
                  prefixIcon: const Icon(Icons.key_outlined),
                  suffixIcon: IconButton(
                    onPressed: _isSaving || _clearStoredApiKey
                        ? null
                        : () {
                            setState(() {
                              _obscureApiKey = !_obscureApiKey;
                            });
                          },
                    tooltip: _obscureApiKey ? 'Show API key' : 'Hide API key',
                    icon: Icon(
                      _obscureApiKey
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              if (!_isEditing) ...<Widget>[
                const SizedBox(height: 20),
                TextFormField(
                  controller: _initialModelController,
                  enabled: !_isSaving,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  validator: _validateInitialModelId,
                  onChanged: (_) {
                    if (_errorMessage != null) {
                      setState(() => _errorMessage = null);
                    }
                  },
                  decoration: const InputDecoration(
                    labelText: 'Initial Model ID (Optional)',
                    hintText:
                        'e.g. gpt-4.1-mini, gemini-2.5-flash, or custom model ID',
                    helperText:
                        'Adds this model immediately so you can start chatting without fetching.',
                    helperMaxLines: 2,
                    prefixIcon: Icon(Icons.memory_outlined),
                  ),
                ),
              ],
              if (_isEditing && _hasExistingStoredKey) ...<Widget>[
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: isDark
                        ? colorScheme.surfaceContainerLow
                        : colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: CheckboxListTile(
                    value: _clearStoredApiKey,
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    title: const Text('Remove stored API key'),
                    subtitle: const Text(
                      'Switch to keyless mode for local or custom gateways',
                    ),
                    onChanged: _isSaving
                        ? null
                        : (bool? value) {
                            final bool shouldClear = value ?? false;
                            setState(() {
                              _clearStoredApiKey = shouldClear;
                              if (shouldClear) {
                                _apiKeyController.clear();
                              }
                              _testResult = null;
                            });
                          },
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Container(
                decoration: BoxDecoration(
                  color: isDark
                      ? colorScheme.surfaceContainerLow
                      : colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: SwitchListTile(
                  value: _isDefault,
                  onChanged: _isSaving
                      ? null
                      : (bool value) {
                          setState(() {
                            _isDefault = value;
                          });
                        },
                  title: const Text('Set as default provider'),
                  subtitle: const Text(
                    'Selected automatically when starting new conversations',
                  ),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _isTesting || _isSaving ? null : _testConnection,
                  icon: _isTesting
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colorScheme.primary,
                          ),
                        )
                      : const Icon(Icons.network_check_outlined),
                  label: Text(
                    _isTesting ? 'Testing Connection...' : 'Test Connection',
                  ),
                ),
              ),
              if (_testResult != null) ...<Widget>[
                const SizedBox(height: 12),
                ConnectionStatusBanner(
                  result: _testResult!,
                  onDismiss: () {
                    setState(() {
                      _testResult = null;
                    });
                  },
                ),
              ],
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _isSaving
                      ? null
                      : () async {
                          await _saveProvider(openModelFetcher: false);
                        },
                  icon: _isSaving
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colorScheme.onPrimary,
                          ),
                        )
                      : const Icon(Icons.check),
                  label: Text(_isEditing ? 'Save Changes' : 'Save'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: _isSaving
                      ? null
                      : () async {
                          await _saveProvider(openModelFetcher: true);
                        },
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('Save & Fetch Models'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ApiFormatSelector extends StatelessWidget {
  const _ApiFormatSelector({
    required this.selectedFormat,
    required this.enabled,
    required this.onChanged,
  });

  final ApiFormat selectedFormat;
  final bool enabled;
  final ValueChanged<ApiFormat> onChanged;

  IconData _iconForFormat(ApiFormat format) {
    return switch (format) {
      ApiFormat.openaiCompatible => Icons.chat_bubble_outline,
      ApiFormat.openaiResponses => Icons.bolt_outlined,
      ApiFormat.gemini => Icons.auto_awesome_outlined,
      ApiFormat.anthropic => Icons.psychology_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (constraints.maxWidth >= 760) {
          return SizedBox(
            width: double.infinity,
            child: SegmentedButton<ApiFormat>(
              segments: <ButtonSegment<ApiFormat>>[
                for (final ApiFormat format in ApiFormat.values)
                  ButtonSegment<ApiFormat>(
                    value: format,
                    icon: Icon(_iconForFormat(format), size: 18),
                    label: Text(format.displayName),
                  ),
              ],
              selected: <ApiFormat>{selectedFormat},
              showSelectedIcon: false,
              onSelectionChanged: enabled
                  ? (Set<ApiFormat> selection) {
                      if (selection.isNotEmpty) {
                        onChanged(selection.first);
                      }
                    }
                  : null,
            ),
          );
        }

        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final ApiFormat format in ApiFormat.values)
              ChoiceChip(
                avatar: Icon(_iconForFormat(format), size: 16),
                label: Text(format.displayName),
                selected: selectedFormat == format,
                onSelected: enabled
                    ? (bool selected) {
                        if (selected) {
                          onChanged(format);
                        }
                      }
                    : null,
              ),
          ],
        );
      },
    );
  }
}

class _InlineErrorBanner extends StatelessWidget {
  const _InlineErrorBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(color: colorScheme.error.withAlpha(80)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.error_outline,
            size: 20,
            color: colorScheme.error,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            tooltip: 'Dismiss error',
            icon: Icon(
              Icons.close,
              size: 18,
              color: colorScheme.onErrorContainer,
            ),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(
              minWidth: 32,
              minHeight: 32,
            ),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }
}
