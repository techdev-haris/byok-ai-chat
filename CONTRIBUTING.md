# Contributing to BYOK AI Chat

Thank you for considering contributing to **BYOK AI Chat**! Whether you are reporting a bug, improving documentation, adding a provider preset, or fixing a protocol edge case, your help is appreciated.

## Getting Started

1. **Fork** the repository and clone your fork locally.
2. **Create a feature branch** from `main`:
   ```bash
   git checkout -b feat/your-change
   ```
3. **Install dependencies**:
   ```bash
   flutter pub get
   ```
4. **Make your changes** following the existing feature-first structure under `lib/core/` and `lib/features/`.

## Code Quality Standards

This project uses strict Dart analyzer settings in `analysis_options.yaml` (`strict-casts`, `strict-inference`, `strict-raw-types`, `directives_ordering`, `prefer_const_constructors`, `prefer_final_locals`, `require_trailing_commas`, `unawaited_futures`, and `avoid_print`).

Before opening a pull request, please ensure:

- [ ] `flutter analyze --no-fatal-infos` completes with zero errors or warnings.
- [ ] `flutter test` passes completely, with new unit tests covering bug fixes or new behavior.
- [ ] No API keys, tokens, personal local URLs, or debug prints are committed.
- [ ] UI changes look clean in both Light and Dark Material 3 themes, on mobile and desktop layouts.

## Submitting a Pull Request

1. Keep pull requests focused on a single feature or fix.
2. Describe **what** changed, **why**, and **how** you verified it.
3. Attach before/after screenshots for visual changes.

GitHub Actions automatically runs analysis, unit tests, and Android/Windows release builds on pushes to `main`.
