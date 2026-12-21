import 'package:byok_ai_chat/core/models/api_format.dart';
import 'package:byok_ai_chat/features/providers/domain/provider_preset.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProviderPresets', () {
    test(
      'exposes curated presets with expected formats and URLs',
      () {
        expect(ProviderPresets.all, hasLength(6));

        final ProviderPreset openRouter = ProviderPresets.all[0];
        expect(openRouter.id, 'openrouter');
        expect(openRouter.name, 'OpenRouter');
        expect(openRouter.apiFormat, ApiFormat.openaiCompatible);
        expect(openRouter.baseUrl, 'https://openrouter.ai/api/v1');
        expect(openRouter.isCustomTemplate, isFalse);

        final ProviderPreset agentRouter = ProviderPresets.all[1];
        expect(agentRouter.id, 'agentrouter');
        expect(agentRouter.name, 'AgentRouter (Local)');
        expect(agentRouter.apiFormat, ApiFormat.openaiCompatible);
        expect(agentRouter.baseUrl, 'http://127.0.0.1:20129/v1');
        expect(
          agentRouter.initialModelIds,
          <String>[
            'agentrouter/gemini-4-carbon',
            'agentrouter/gemini-4-neon',
          ],
        );
        expect(agentRouter.isCustomTemplate, isFalse);

        final ProviderPreset gemini = ProviderPresets.all[2];
        expect(gemini.id, 'gemini');
        expect(gemini.name, 'Google Gemini');
        expect(gemini.apiFormat, ApiFormat.gemini);
        expect(
          gemini.baseUrl,
          'https://generativelanguage.googleapis.com/v1beta',
        );
        expect(gemini.isCustomTemplate, isFalse);

        final ProviderPreset anthropic = ProviderPresets.all[3];
        expect(anthropic.id, 'anthropic');
        expect(anthropic.name, 'Anthropic');
        expect(anthropic.apiFormat, ApiFormat.anthropic);
        expect(anthropic.baseUrl, 'https://api.anthropic.com/v1');
        expect(anthropic.isCustomTemplate, isFalse);

        final ProviderPreset openai = ProviderPresets.all[4];
        expect(openai.id, 'openai');
        expect(openai.name, 'OpenAI');
        expect(openai.apiFormat, ApiFormat.openaiResponses);
        expect(openai.baseUrl, 'https://api.openai.com/v1');
        expect(openai.isCustomTemplate, isFalse);

        final ProviderPreset custom = ProviderPresets.all[5];
        expect(custom.id, 'custom');
        expect(custom.name, 'Custom');
        expect(custom.apiFormat, ApiFormat.openaiCompatible);
        expect(custom.baseUrl, isEmpty);
        expect(custom.requiresApiKey, isFalse);
        expect(custom.isCustomTemplate, isTrue);

        expect(
          ProviderPresets.findById('openrouter'),
          ProviderPresets.openRouter,
        );
        expect(
          ProviderPresets.findById('agentrouter'),
          ProviderPresets.agentRouter,
        );
        expect(ProviderPresets.findById('gemini'), ProviderPresets.gemini);
        expect(
          ProviderPresets.findById('anthropic'),
          ProviderPresets.anthropic,
        );
        expect(ProviderPresets.findById('openai'), ProviderPresets.openai);
        expect(ProviderPresets.findById('custom'), ProviderPresets.custom);
        expect(ProviderPresets.findById('unknown'), isNull);
      },
    );

    test('excludes all forbidden credit-relay providers', () {
      const List<String> forbiddenProviders = <String>[
        'jarvis',
        'xingchi',
        'patchbay',
        'omni ai',
        'omniai',
      ];

      for (final ProviderPreset preset in ProviderPresets.all) {
        final String searchableText = <String>[
          preset.id,
          preset.name,
          preset.baseUrl,
          preset.description,
        ].join(' ').toLowerCase();

        for (final String forbidden in forbiddenProviders) {
          expect(
            searchableText,
            isNot(contains(forbidden)),
            reason:
                'Preset "${preset.name}" must not reference "$forbidden".',
          );
        }
      }
    });
  });
}
