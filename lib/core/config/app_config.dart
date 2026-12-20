/// Centralized application configuration for AdMob App Open Ads and provider
/// referral / API key sign-up links.
abstract final class AppConfig {
  // ---------------------------------------------------------------------------
  // AdMob App Open Ad Configuration (Single Ad Slot Only)
  // ---------------------------------------------------------------------------

  /// Keep `true` during development and testing so Google's official Android
  /// test App Open ad unit ID is always used and real ads are never clicked
  /// during development.
  ///
  /// Set to `false` ONLY for the final signed store/public release after
  /// filling in [productionAndroidAppOpenAdUnitId] (and updating the AdMob
  /// Application ID in `AndroidManifest.xml`).
  static const bool useTestAds = true;

  /// Official Google AdMob Android test App Open ad unit ID.
  static const String testAndroidAppOpenAdUnitId =
      'ca-app-pub-3940256099942544/9257395921';

  /// Official Google AdMob Android test Application ID.
  ///
  /// Use this value for `com.google.android.gms.ads.APPLICATION_ID` in
  /// `android/app/src/main/AndroidManifest.xml` during development and testing.
  static const String testAndroidAppId =
      'ca-app-pub-3940256099942544~3347511713';

  /// Production Android App Open ad unit ID.
  ///
  /// Replace this placeholder with your real AdMob App Open ad unit ID
  /// (`ca-app-pub-XXXXXXXXXXXXXXXX/YYYYYYYYYY`) before setting [useTestAds]
  /// to `false` for release builds.
  static const String productionAndroidAppOpenAdUnitId =
      'REPLACE_WITH_YOUR_ADMOB_APP_OPEN_AD_UNIT_ID';

  /// Active Android App Open ad unit ID.
  ///
  /// Always falls back safely to [testAndroidAppOpenAdUnitId] whenever
  /// [useTestAds] is `true`, or when [productionAndroidAppOpenAdUnitId] is
  /// empty, still a `REPLACE_WITH_...` placeholder, or does not start with
  /// `ca-app-pub-`.
  static String get androidAppOpenAdUnitId {
    return resolveAndroidAppOpenAdUnitId(
      useTestAds: useTestAds,
      productionAdUnitId: productionAndroidAppOpenAdUnitId,
    );
  }

  /// Resolves the Android App Open ad unit ID for the supplied [useTestAds]
  /// flag and [productionAdUnitId], always falling back to
  /// [testAndroidAppOpenAdUnitId] if test mode is enabled or the production ID
  /// is missing/invalid.
  static String resolveAndroidAppOpenAdUnitId({
    required bool useTestAds,
    required String productionAdUnitId,
  }) {
    final String candidate = productionAdUnitId.trim();
    if (useTestAds ||
        candidate.isEmpty ||
        candidate.startsWith('REPLACE_WITH_') ||
        !candidate.startsWith('ca-app-pub-')) {
      return testAndroidAppOpenAdUnitId;
    }
    return candidate;
  }

  // ---------------------------------------------------------------------------
  // Provider Referral & Sign-Up URLs
  // ---------------------------------------------------------------------------

  /// Optional OpenRouter referral URL.
  ///
  /// Replace this placeholder with your own `https://` OpenRouter referral URL
  /// when ready. While left as a placeholder, [resolveOpenRouterUri] falls
  /// back to [defaultOpenRouterKeysUrl].
  // ignore: constant_identifier_names
  static const String OPENROUTER_REFERRAL_URL =
      'REPLACE_WITH_YOUR_OPENROUTER_REFERRAL_URL';

  /// Optional Google AI Studio / Gemini referral URL.
  ///
  /// Replace this placeholder with your own `https://` Gemini referral URL
  /// when ready. While left as a placeholder, [resolveGeminiUri] falls back
  /// to [defaultGeminiStudioKeysUrl].
  // ignore: constant_identifier_names
  static const String GEMINI_REFERRAL_URL =
      'REPLACE_WITH_YOUR_GEMINI_REFERRAL_URL';

  /// Official non-referral fallback URL for obtaining an OpenRouter API key.
  static const String defaultOpenRouterKeysUrl = 'https://openrouter.ai/keys';

  /// Official non-referral fallback URL for obtaining a Google Gemini API key.
  static const String defaultGeminiStudioKeysUrl =
      'https://aistudio.google.com/apikey';

  /// Resolves [OPENROUTER_REFERRAL_URL] when it is a valid `https://` URL and
  /// not a placeholder; otherwise falls back to [defaultOpenRouterKeysUrl].
  static Uri resolveOpenRouterUri() {
    return _resolveConfiguredHttpsUri(
      configuredUrl: OPENROUTER_REFERRAL_URL,
      fallbackUrl: defaultOpenRouterKeysUrl,
    );
  }

  /// Resolves [GEMINI_REFERRAL_URL] when it is a valid `https://` URL and not
  /// a placeholder; otherwise falls back to [defaultGeminiStudioKeysUrl].
  static Uri resolveGeminiUri() {
    return _resolveConfiguredHttpsUri(
      configuredUrl: GEMINI_REFERRAL_URL,
      fallbackUrl: defaultGeminiStudioKeysUrl,
    );
  }

  static Uri _resolveConfiguredHttpsUri({
    required String configuredUrl,
    required String fallbackUrl,
  }) {
    final String trimmed = configuredUrl.trim();
    if (trimmed.isNotEmpty && !trimmed.startsWith('REPLACE_WITH_')) {
      final Uri? parsed = Uri.tryParse(trimmed);
      if (parsed != null &&
          parsed.scheme == 'https' &&
          parsed.host.isNotEmpty) {
        return parsed;
      }
    }
    return Uri.parse(fallbackUrl);
  }
}
