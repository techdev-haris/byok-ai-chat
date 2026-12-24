# Security Policy

## Security Architecture

BYOK AI Chat is designed around local-first credential and data safety:

- **API Key Isolation** — Provider API keys and the local proxy bearer key are stored exclusively via `flutter_secure_storage` (Android Keystore / Windows Credential Manager), never in plaintext SQLite tables or SharedPreferences.
- **Direct Provider Traffic** — Chat messages and attachments are sent directly to the endpoints configured by the user.
- **Loopback-Only Proxy** — On Windows, the Local AI Proxy binds only to `127.0.0.1` and requires Bearer token authentication by default.
- **Redacted Error Handling** — Network exceptions are sanitized before display so tokens and headers are not leaked in UI error banners.

## Supported Versions

Security fixes are applied to the latest commit on the `main` branch.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report potential security issues privately via **GitHub Security Advisories** ("Report a vulnerability" under the repository's **Security** tab), including:

- A clear description of the vulnerability and its potential impact.
- Steps to reproduce or a minimal proof of concept.
- Any suggested fix or mitigation, if available.

We aim to acknowledge reports within 72 hours and coordinate a fix before public disclosure.
