<p align="center">
  <img src="docs/assets/banner.png" alt="BYOK AI Chat Banner" width="100%" />
</p>

<p align="center">
  <a href="https://github.com/techdev-haris/byok-ai-chat/actions/workflows/build-apk.yml">
    <img src="https://github.com/techdev-haris/byok-ai-chat/actions/workflows/build-apk.yml/badge.svg" alt="Android Build" />
  </a>
  <a href="https://github.com/techdev-haris/byok-ai-chat/actions/workflows/build-windows.yml">
    <img src="https://github.com/techdev-haris/byok-ai-chat/actions/workflows/build-windows.yml/badge.svg" alt="Windows Build" />
  </a>
  <img src="https://img.shields.io/badge/Flutter-3.22%2B-02569B?logo=flutter&logoColor=white" alt="Flutter 3.22+" />
  <img src="https://img.shields.io/badge/Platforms-Android%20%7C%20Windows-0F766E" alt="Platforms: Android | Windows" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" />
  </a>
</p>

<p align="center">
  <strong>Bring Your Own Key (BYOK) multimodal AI chat for Android &amp; Windows — with a built-in Local AI Proxy for desktop coding tools.</strong>
</p>

---

**BYOK AI Chat** is a free, open-source, privacy-first AI chat application built with Flutter and Material 3. Connect your own API keys from **OpenRouter**, **Google Gemini**, **Anthropic**, **OpenAI**, **Ollama**, or any custom self-hosted endpoint—with no middleman servers, no subscriptions, and zero telemetry.

On Windows, BYOK AI Chat also includes a **loopback-only Local AI Proxy** (`127.0.0.1`) that exposes all your configured providers and models to **VS Code**, **Codex**, **OpenCode**, and any OpenAI-compatible CLI or SDK.

## Highlights

- **Multi-Provider, 4 Native Wire Formats** — Speak directly to OpenAI Chat Completions, OpenAI Responses, Anthropic Messages, and Google Gemini endpoints from one unified interface.
- **One-Tap Model Switching & Discovery** — Fetch live model catalogs automatically from your providers, or add custom model IDs manually and switch mid-conversation.
- **Multimodal Chat** — Real-time SSE token streaming, Markdown rendering with syntax-highlighted code blocks, camera/gallery image attachments (Vision), and voice-to-text input.
- **Per-Chat Controls & Local History** — Customize system prompts, temperature, and max tokens per conversation; search, pin, rename, and organize chats stored locally in SQLite.
- **Local-First Privacy** — API keys are stored only in OS secure storage (`flutter_secure_storage`), conversations stay on your device, and requests go directly to your chosen provider.
- **Built-in Free API Key Guide** — Step-by-step in-app onboarding for getting started with free developer keys from Google AI Studio or OpenRouter in under a minute.
- **Windows Local AI Proxy** — Route VS Code extensions, Codex, OpenCode, and local CLI tools through your configured providers with cross-protocol translation, tool calling, and vision support.

## Screenshots

### Android (Material 3)

| Multimodal Chat & Streaming | Multi-Provider Manager | Get a Free API Key | Chat History & Drawer |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/chat.png" alt="Multimodal Chat Screen" width="210" /> | <img src="docs/screenshots/providers.png" alt="AI Providers Screen" width="210" /> | <img src="docs/screenshots/free-api-key.png" alt="Get Free API Key Guide" width="210" /> | <img src="docs/screenshots/history-settings.png" alt="Chat History Drawer" width="210" /> |

### Windows Desktop — Local AI Proxy

<p align="center">
  <img src="docs/screenshots/local-proxy.png" alt="Windows Local AI Proxy Screen" width="100%" />
</p>

## Supported Providers & Wire Formats

BYOK AI Chat ships with 6 curated presets and full support for custom endpoints:

| Preset | Wire Format | Default Endpoint | API Key |
| :--- | :--- | :--- | :--- |
| **OpenRouter** | OpenAI Compatible (`/chat/completions`) | `https://openrouter.ai/api/v1` | Required (`sk-or-v1-...`) |
| **Google Gemini** | Google Gemini (`/v1beta`) | `https://generativelanguage.googleapis.com/v1beta` | Required (`AIza...`, free tier) |
| **Anthropic** | Anthropic Messages (`/v1/messages`) | `https://api.anthropic.com/v1` | Required (`sk-ant-...`) |
| **OpenAI** | OpenAI Responses (`/v1/responses`) | `https://api.openai.com/v1` | Required (`sk-...`) |
| **Ollama (Local)** | OpenAI Compatible (`/chat/completions`) | `http://127.0.0.1:11434/v1` | Optional |
| **Custom** | Any of the 4 supported formats | User-defined URL | Optional |

## Quick Start

### 1. Download a Prebuilt Artifact (CI)

Every push to `main` builds Android and Windows artifacts automatically via GitHub Actions:

- **Android APK / AAB**: [Build Android Release APK & AAB](https://github.com/techdev-haris/byok-ai-chat/actions/workflows/build-apk.yml)
- **Windows Desktop (`.zip`)**: [Build Windows Desktop Release](https://github.com/techdev-haris/byok-ai-chat/actions/workflows/build-windows.yml)

### 2. Connect Your First Provider

1. Launch **BYOK AI Chat** and open **AI Providers** (or tap **Get a Free API Key** for guided setup with Google AI Studio or OpenRouter).
2. Pick a preset—such as **Google Gemini**, **OpenRouter**, **Anthropic**, **OpenAI**, **Ollama (Local)**, or **Custom**.
3. Paste your API key (optional for local servers like Ollama), tap **Test Connection**, and **Fetch Models** (or add model IDs manually).
4. Return to the chat screen, pick your model from the top bar, and start chatting.

## Windows Local AI Proxy

On Windows, open **Local AI Proxy** from the top bar, navigation drawer, or Settings to expose all configured providers locally on `http://127.0.0.1:8765/v1` (port configurable).

### Supported Proxy Routes

| Method | Route | Description |
| :--- | :--- | :--- |
| `GET` | `/health` | Loopback health check |
| `GET` | `/v1/models` | Aggregated model catalog (`<provider-alias>/<model-id>`) |
| `POST` | `/v1/chat/completions` | OpenAI Chat Completions (pass-through + cross-format translation) |
| `POST` | `/v1/responses` | OpenAI Responses API (pass-through + cross-format translation) |
| `POST` | `/v1/messages` | Anthropic Messages API (pass-through + cross-format translation) |

### Connecting Desktop Tools

The **Local AI Proxy** screen generates ready-to-copy snippets for your active port, bearer key, and model IDs:

- **VS Code Extensions** (Copilot BYOK, Cline, Roo Code, Continue): Select **OpenAI Compatible**, set Base URL to `http://127.0.0.1:8765/v1`, paste your Proxy API Key, and choose any routed model ID.
- **Codex** (`~/.codex/config.toml`): Copy the generated `wire_api = "responses"` config block and set `BYOK_PROXY_API_KEY`.
- **OpenCode** (`~/.config/opencode/opencode.json`): Merge the generated `@ai-sdk/openai-compatible` provider block.
- **Any CLI / SDK**: Export `OPENAI_BASE_URL`, `OPENAI_API_KEY`, and `OPENAI_MODEL` from the **Env / CLI** tab.

## Privacy & Security

- **No Intermediary Backend** — Prompts, images, and replies travel directly between your device and the AI provider you configure.
- **Encrypted Key Storage** — Provider API keys and the local proxy bearer token are stored exclusively via `flutter_secure_storage` (Android Keystore / Windows Credential Manager) and are never persisted in SQLite.
- **Loopback-Only Proxy** — The Windows proxy binds strictly to `127.0.0.1` and enforces Bearer token authentication by default.
- **Error Sanitization** — Sensitive credentials are redacted from surfaced network error messages.

For security disclosures, see [SECURITY.md](SECURITY.md).

## Architecture

```text
lib/
├── main.dart                     # App entrypoint, SQLite FFI init, theme & router shell
├── core/
│   ├── ads/                      # Optional cold-start mobile ad manager (disabled on desktop)
│   ├── config/                   # Centralized runtime configuration & safe defaults
│   ├── database/                 # Local SQLite schema, migrations & connection manager
│   ├── models/                   # Immutable provider, model, chat & request entities
│   ├── network/                  # Dio client, SSE streaming parser & 4-format payload mappers
│   ├── proxy/                    # Loopback multi-protocol proxy server & codec
│   ├── router/                   # GoRouter route definitions
│   ├── storage/                  # OS-backed secure API key repository
│   ├── theme/                    # Material 3 light & dark design tokens
│   └── utils/                    # Multimodal image compression & helpers
└── features/
    ├── chat/                     # Streaming chat UI, Markdown/code blocks, voice & vision
    ├── history/                  # Searchable, pinnable local chat history drawer
    ├── providers/                # Curated presets, provider CRUD & live model fetcher
    ├── proxy/                    # Windows proxy controls & client snippet generators
    └── settings/                 # Theme preferences & free API key onboarding
```

## Build From Source

### Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) `3.22+` (Dart `3.4+`)
- Android SDK / JDK 21 (for Android builds) or Visual Studio Desktop C++ workload (for Windows builds)

### Setup & Run

Platform directories (`android/`, `windows/`) are generated on demand so the repository stays lean and cleanly scannable:

```bash
# 1. Clone the repository
git clone https://github.com/techdev-haris/byok-ai-chat.git
cd byok-ai-chat

# 2. Generate platform scaffolding as needed (without overwriting lib/ or pubspec.yaml)
flutter create . --platforms=android,windows --org com.byokai.chat --project-name byok_ai_chat --no-pub

# 3. Install dependencies
flutter pub get

# 4. Run static analysis & unit tests
flutter analyze --no-fatal-infos
flutter test

# 5. Run on a connected device or Windows desktop
flutter run -d windows
# or: flutter run -d android
```

### Release Builds

```bash
# Android APK / AAB
flutter build apk --release
flutter build appbundle --release

# Windows Desktop
flutter build windows --release
```

## Contributing

Contributions, bug reports, and feature ideas are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.

## License

Licensed under the [MIT License](LICENSE).
