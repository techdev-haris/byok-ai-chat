import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/config.dart';
import '../../../core/theme/theme.dart';

/// Simple, step-by-step guide helping users obtain a free BYOK API key from
/// OpenRouter or Google AI Studio (Gemini).
class GetFreeApiKeyScreen extends StatefulWidget {
  const GetFreeApiKeyScreen({
    super.key,
    this.onOpenProviders,
  });

  /// Optional callback to jump straight to the AI Providers screen after
  /// copying a key.
  final VoidCallback? onOpenProviders;

  @override
  State<GetFreeApiKeyScreen> createState() => _GetFreeApiKeyScreenState();
}

class _GetFreeApiKeyScreenState extends State<GetFreeApiKeyScreen> {
  String? _launchingProviderId;

  Future<void> _openExternalProvider({
    required String providerId,
    required String providerName,
    required Uri uri,
  }) async {
    if (_launchingProviderId != null) {
      return;
    }

    setState(() {
      _launchingProviderId = providerId;
    });

    try {
      final bool launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!mounted) {
        return;
      }
      if (!launched) {
        _showSnackBar(
          'Unable to open $providerName in your browser. Please try again.',
        );
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
      _showSnackBar(
        'Could not launch browser for $providerName. Please check your device browser settings.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _launchingProviderId = null;
        });
      }
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) {
      return;
    }
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final TextTheme textTheme = theme.textTheme;
    final VoidCallback? onOpenProviders = widget.onOpenProviders;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Get a free API key'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: <Widget>[
            _PrivacyBanner(
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),
            const SizedBox(height: 20),
            _ProviderKeyGuideCard(
              title: 'OpenRouter',
              badgeLabel: 'Many free models',
              icon: Icons.hub_outlined,
              steps: const <String>[
                'Create a free account on OpenRouter and open the API Keys page.',
                'Create a new key and copy it.',
                'Return to this app, pick the OpenRouter preset, paste your key, and fetch models (many free models are available).',
              ],
              buttonLabel: 'Open OpenRouter',
              isLaunching: _launchingProviderId == 'openrouter',
              isDisabled: _launchingProviderId != null,
              onPressed: () {
                unawaited(
                  _openExternalProvider(
                    providerId: 'openrouter',
                    providerName: 'OpenRouter',
                    uri: AppConfig.resolveOpenRouterUri(),
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            _ProviderKeyGuideCard(
              title: 'Google AI Studio (Gemini)',
              badgeLabel: 'Free tier available',
              icon: Icons.auto_awesome_outlined,
              steps: const <String>[
                'Sign in to Google AI Studio with your Google account.',
                'Click Create API key and copy the generated key.',
                'Return to this app, pick the Google Gemini preset, paste your key, and fetch Gemini models.',
              ],
              buttonLabel: 'Open Google AI Studio',
              isLaunching: _launchingProviderId == 'gemini',
              isDisabled: _launchingProviderId != null,
              onPressed: () {
                unawaited(
                  _openExternalProvider(
                    providerId: 'gemini',
                    providerName: 'Google AI Studio',
                    uri: AppConfig.resolveGeminiUri(),
                  ),
                );
              },
            ),
            if (onOpenProviders != null) ...<Widget>[
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onOpenProviders,
                  icon: const Icon(Icons.hub_outlined),
                  label: const Text('Go to AI Providers'),
                ),
              ),
            ],
            const SizedBox(height: 20),
            _ReferralDisclosureCard(
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),
          ],
        ),
      ),
    );
  }
}

class _PrivacyBanner extends StatelessWidget {
  const _PrivacyBanner({
    required this.colorScheme,
    required this.textTheme,
  });

  final ColorScheme colorScheme;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withAlpha(140),
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        border: Border.all(
          color: colorScheme.primary.withAlpha(64),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.verified_user_outlined,
              size: 22,
              color: colorScheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Free & Private (Bring Your Own Key)',
                  style: textTheme.titleSmall?.copyWith(
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'This app is free—you bring your own API key (BYOK). The '
                  'developer never sees your API keys or chats. Your keys stay '
                  'encrypted in Android secure storage on your device only.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onPrimaryContainer.withAlpha(220),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProviderKeyGuideCard extends StatelessWidget {
  const _ProviderKeyGuideCard({
    required this.title,
    required this.badgeLabel,
    required this.icon,
    required this.steps,
    required this.buttonLabel,
    required this.isLaunching,
    required this.isDisabled,
    required this.onPressed,
  });

  final String title;
  final String badgeLabel;
  final IconData icon;
  final List<String> steps;
  final String buttonLabel;
  final bool isLaunching;
  final bool isDisabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final TextTheme textTheme = theme.textTheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    return Material(
      color: isDark
          ? colorScheme.surfaceContainerLow
          : colorScheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    icon,
                    size: 22,
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        style: textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        badgeLabel,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (int index = 0; index < steps.length; index++) ...<Widget>[
              _NumberedStepRow(
                stepNumber: index + 1,
                text: steps[index],
              ),
              if (index < steps.length - 1) const SizedBox(height: 10),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: isDisabled ? null : onPressed,
                icon: isLaunching
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colorScheme.onPrimary,
                        ),
                      )
                    : const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text(buttonLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NumberedStepRow extends StatelessWidget {
  const _NumberedStepRow({
    required this.stepNumber,
    required this.text,
  });

  final int stepNumber;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Text(
            '$stepNumber',
            style: theme.textTheme.labelMedium?.copyWith(
              color: colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ReferralDisclosureCard extends StatelessWidget {
  const _ReferralDisclosureCard({
    required this.colorScheme,
    required this.textTheme,
  });

  final ColorScheme colorScheme;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.info_outline,
              size: 18,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Some links may be referral links. They cost you nothing extra.',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
