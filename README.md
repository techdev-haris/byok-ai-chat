# BYOK AI Chat

A free, open-source **Bring Your Own Key (BYOK)** multimodal AI chat app for Android and Windows, built with Flutter and Material 3. Connect your own API keys from OpenRouter, Google Gemini, Anthropic, OpenAI, or any custom gateway/self-hosted server. The Windows build can also expose those providers through a local OpenAI-compatible proxy for VS Code, Antigravity, Codex, OpenCode, and other clients.

## Overview

BYOK AI Chat gives you a fast, native Android AI chat workspace powered directly by the providers and models you choose:

- **Flutter + Material 3**: Clean adaptive light/dark UI built with Riverpod state management and `go_router`.
- **Real-time SSE Streaming**: Token-by-token responses powered by Dio SSE streaming with cancel/stop and retry support.
- **Multimodal Vision Input**: Attach images from the camera or gallery, automatically resized and compressed before sending.
- **Voice-to-Text Input**: Speak directly into the chat composer using on-device speech recognition (`speech_to_text`).
- **Rich Markdown & Code Blocks**: Full Markdown rendering with syntax-highlighted code blocks and one-tap copy buttons.
- **Per-Chat Controls**: Customize the system prompt and temperature per conversation, and switch providers or models on the fly.
- **Local History Drawer**: Searchable local chat history stored on-device with `sqflite`.
- **On-Device Key Security**: API keys are stored exclusively in platform secure storage (`flutter_secure_storage`; Android uses EncryptedSharedPreferences and Windows uses the platform credential store).
- **Windows Local Proxy**: Route OpenAI Chat Completions and Responses requests through `127.0.0.1`, with model aliases mapped to any configured provider.

## Screenshots

> Add real screenshots under `docs/screenshots/` before publishing the repository.

| Chat & Streaming | Provider Setup | Get a Free API Key | Chat History & Settings |
| :---: | :---: | :---: | :---: |
| ![Chat Screen](docs/screenshots/chat.png) | ![Providers Screen](docs/screenshots/providers.png) | ![Free API Key Screen](docs/screenshots/free-api-key.png) | ![History & Settings](docs/screenshots/history-settings.png) |

## Supported API Types

BYOK AI Chat supports **4 wire formats** out of the box:

1. **OpenAI Chat Completions** (`/chat/completions`) — Compatible with OpenRouter, OpenAI-compatible gateways, and local/self-hosted servers (such as Ollama, LM Studio, or vLLM).
2. **OpenAI Responses** (`/responses`) — Supports modern OpenAI models (including reasoning models), automatically maps `max_tokens` to `max_output_tokens`, and handles `incomplete` response statuses gracefully.
3. **Anthropic Messages** (`/messages`) — Native support for Anthropic Claude models with SSE streaming and vision payloads.
4. **Google Gemini** (`:streamGenerateContent?alt=sse`) — Native Gemini streaming with `inlineData` base64 vision payloads.

### Built-in Provider Presets

When adding a provider, choose from five quick-fill presets:

- **OpenRouter** (OpenAI Chat Completions)
- **Google Gemini** (Google Gemini API)
- **Anthropic** (Anthropic Messages API)
- **OpenAI** (OpenAI Responses API)
- **Custom** (any custom gateway, proxy, or self-hosted server with configurable URL, API type, and optional API key)

## How to Add an API Key

1. Open the app and go to **Settings → AI Providers** (or tap **Get a free API key** from the welcome screen or settings).
2. Need a free key? Open **Get a free API key** inside the app for guided links to **OpenRouter** (many free models) and **Google AI Studio** (Gemini free tier), then copy your newly created key.
3. Tap **Add Provider** and pick a preset (**OpenRouter**, **Google Gemini**, **Anthropic**, **OpenAI**, or **Custom**).
4. Paste your API key and tap **Test Connection** to verify credentials.
5. Tap **Fetch Models** to pull available models from the provider, or manually enter a custom model ID, then save and start chatting.

## Windows Local Proxy

The Windows desktop build keeps the same provider editor and adds a local proxy control screen. Add a provider by entering its URL, API key, and one of these wire formats:

- **OpenAI Compatible**: `/v1/chat/completions` providers such as OpenRouter, Ollama, LM Studio, vLLM, and custom gateways.
- **OpenAI Responses**: `/v1/responses` providers, including current OpenAI Responses compatible gateways.
- **Anthropic**: native `/v1/messages` providers with vision content support.
- **Google Gemini**: native Gemini `generateContent` and streaming endpoints with inline image data.

For the AgentRouter models exposed by the local agy-byom/Kilo gateway, choose **AgentRouter (Local Gateway)**. It pre-fills `http://127.0.0.1:20129/v1` and seeds `agentrouter/gemini-4-carbon` plus `agentrouter/gemini-4-neon` when saved. Paste the local gateway's Bearer key; edit the URL if that service uses a different port. These are gateway-routed model IDs, not direct Google AI Studio model IDs.

The proxy listens only on the local machine and requires its generated bearer key:

```text
Base URL: http://127.0.0.1:8765/v1
API key:  copy the key shown by Settings -> Local Proxy
```

Models are exposed as `provider-alias/model-id` entries from **GET `/v1/models`**. Use the namespaced ID when two providers expose the same model name. The proxy also accepts plain model IDs when exactly one configured provider owns that model, and falls back to the selected default provider otherwise.

For clients that support OpenAI-compatible environment variables:

```text
OPENAI_BASE_URL=http://127.0.0.1:8765/v1
OPENAI_API_KEY=<local-proxy-key>
OPENAI_MODEL=<provider-alias/model-id>
```

In VS Code, Antigravity (`agy-byom`), Codex, or OpenCode:

- **agy-byom (Antigravity + VS Code)**: Open **Local AI Proxy** from the top bar or drawer and click **Sync Models to agy-byom** (passes the proxy key via `BYOK_PROXY_API_KEY` env var and runs `agy-byom sync-antigravity --unlock-orchestrator --vscode`).
- **Codex**: Copy the generated `[model_providers.byok_proxy]` snippet (`wire_api = "responses"`) into `~/.codex/config.toml` and set `BYOK_PROXY_API_KEY`.
- **OpenCode / VS Code**: Copy the generated provider JSON snippet or configure the custom OpenAI-compatible Base URL, proxy key, and `<provider-alias>/<model-id>`.

The proxy supports `/v1/models`, `/v1/chat/completions`, `/v1/responses`, and `/v1/messages` with lossless pass-through for matching formats and full cross-protocol tool-calling and image translation across all four provider types. API keys are never returned by the proxy or written to request logs.

## Privacy & Security

- **Keys Stay Local**: API keys are stored exclusively in platform secure storage and never written to plaintext SQLite tables or logs.
- **Local-Only Conversations**: Conversations, messages, and image thumbnails remain locally on your device in an on-device `sqflite` database.
- **Loopback Proxy Only**: The Windows proxy binds to `127.0.0.1`, requires its local bearer key, and forwards requests only to providers you configure.
- **No Developer Backend or Account**: There is no developer-hosted proxy, no account sign-up, and no analytics or telemetry SDK.
- **Direct or Loopback Requests**: Mobile chat requests go directly to the provider. Windows proxy requests stay on `127.0.0.1` and then forward to the provider you configured. The developer never sees your API keys or chat messages.

## Monetization — One-Ad Model

BYOK AI Chat is completely free to use. To keep it free without cluttering the chat experience, it uses a strict **One-Ad Model**:

- Shows **at most one AdMob App Open ad when the app opens**.
- **No banner ads**, **no interstitial ads during chat**, and **no rewarded ads**.
- **No ad on screen rotation** or configuration changes.
- **Graceful fallback**: The app works normally offline or whenever an ad fails to load.

## Referral Disclosure

> Some links on the 'Get a free API key' screen may be referral links. They cost you nothing extra.

## Configuration Before Public Release

Before publishing a signed public release or store build, complete this checklist:

1. **AdMob Ad Unit & Referral Links (`lib/core/config/app_config.dart`)**:
   - Replace `productionAndroidAppOpenAdUnitId` with your real AdMob Android App Open ad unit ID (`ca-app-pub-XXXXXXXXXXXXXXXX/YYYYYYYYYY`).
   - Switch `useTestAds` from `true` to `false` for final public release builds.
   - Optionally replace `OPENROUTER_REFERRAL_URL` and `GEMINI_REFERRAL_URL` with your `https://` referral URLs (leaving placeholders safely falls back to the official non-referral key pages).
2. **Android AdMob Application ID (`AndroidManifest.xml` / GitHub Actions)**:
   - Update `com.google.android.gms.ads.APPLICATION_ID` in `android/app/src/main/AndroidManifest.xml` (or set the `ADMOB_ANDROID_APP_ID` repository secret in GitHub Actions) from Google's test App ID (`ca-app-pub-3940256099942544~3347511713`) to your production AdMob Android App ID.
3. **Android Release Signing Keystore**:
   - Generate a release keystore (`.jks`) and configure `android/key.properties` for release signing.
   - Never commit `android/key.properties`, `*.jks`, `*.keystore`, or secrets to Git (already excluded by `.gitignore`).

## Build Instructions

### Local Build (Flutter)

Prerequisites: Flutter Stable (`>=3.22.0`), Dart (`>=3.4.0`), Java 21, and Android SDK.

```bash
# 1. Generate the Android scaffold if android/ is not present
flutter create . --platforms=android --org com.byokai.chat --project-name byok_ai_chat

# 2. Ensure AndroidManifest.xml has your permissions, <queries>, and AdMob APPLICATION_ID,
#    and android/app/build.gradle(.kts) sets minSdk >= 23.

# 3. Install dependencies
flutter pub get

# 4. Run static analysis and tests
flutter analyze
flutter test

# 5. Build a release APK (direct install)
flutter build apk --release

# 6. Build a release Android App Bundle (Google Play)
flutter build appbundle --release
```

Build outputs:
- APK: `build/app/outputs/flutter-apk/app-release.apk`
- AAB: `build/app/outputs/bundle/release/app-release.aab`

### Cloud Build (GitHub Actions)

This repository includes `.github/workflows/build-apk.yml`, which automatically runs on pushes to `main`/`master` and supports manual runs via **Actions → Build Android Release APK & AAB → Run workflow**:

1. Generates the Android scaffold if `android/` is absent.
2. Patches `AndroidManifest.xml` (permissions, speech recognition & `https` `VIEW` `<queries>`, launcher label, and AdMob `APPLICATION_ID` from `secrets.ADMOB_ANDROID_APP_ID` or Google's test App ID fallback) and enforces `minSdk >= 23` in Gradle.
3. Runs `flutter pub get`, `flutter analyze --no-fatal-infos`, and `flutter test`.
4. Builds and uploads both release artifacts:
    - `byok-ai-chat-release-apk` (`app-release.apk`)
    - `byok-ai-chat-release-aab` (`app-release.aab`)

### Windows Desktop Build

Prerequisites: Flutter Stable (`>=3.22.0`) with Windows desktop enabled and Visual Studio 2022 with the **Desktop development with C++** workload.

```bash
# 1. Generate the Windows runner if it is not present
flutter create . --platforms=windows --org com.byokai.chat --project-name byok_ai_chat

# 2. Install dependencies and build
flutter pub get
flutter build windows --release
```

The desktop executable is produced under `build/windows/x64/runner/Release/`. GitHub Actions also publishes the complete folder as `byok-ai-chat-windows-release.zip`.
