# Project Rules & Architecture Guidelines

## Tech Stack
- **Framework:** Flutter (Latest Stable, Dart 3+, Material 3)
- **State Management:** Riverpod (`flutter_riverpod`)
- **Local Database:** `sqflite` (for chats, messages, and image paths)
- **Secure Storage:** `flutter_secure_storage` (exclusively for API keys)
- **Networking:** `dio` (with Server-Sent Events / Byte-stream handling for real-time token streaming)
- **Multimodal:** `image_picker` (Gallery/Camera) & `speech_to_text` (Voice input)
- **Markdown:** `flutter_markdown` with syntax highlighting and code copy functionality

## Coding & Architecture Standards
1. **Feature-First Clean Architecture:** Organize code into `lib/features/{providers,chat,settings,history}` and `lib/core/{network,database,theme,utils}`.
2. **Strict Typing & Error Handling:** Never ignore exceptions. Catch `DioException`, network timeouts, HTTP 401/429 errors, and display user-friendly SnackBars or inline error states.
3. **Unified API Normalization:** All AI providers (OpenAI-Compatible, Gemini, Anthropic) must pass through a single `AiClientService` interface so the UI remains provider-agnostic.
4. **Security:** Never log API keys to the console or store them in `sqflite` or `shared_preferences`. Always use `flutter_secure_storage`.
5. **Multimodal Handling:** Resize/compress images before converting them to Base64 for API payloads to prevent memory crashes and payload size errors.

## Execution Protocol
- Always build step-by-step. Never dump the entire codebase in a single turn.
- Verify `pubspec.yaml` compatibility before writing feature code.
- Ensure zero lint warnings and clean, modular widgets.
