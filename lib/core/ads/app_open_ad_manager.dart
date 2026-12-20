import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../config/app_config.dart';

/// Callback signature used to initialize the Google Mobile Ads SDK.
typedef InitializeMobileAdsCallback = Future<void> Function();

/// Callback signature used to load a Google Mobile Ads [AppOpenAd].
typedef LoadAppOpenAdCallback = Future<void> Function({
  required String adUnitId,
  required void Function(AppOpenAd ad) onAdLoaded,
  required void Function(LoadAdError error) onAdFailedToLoad,
});

/// Manages the single cold-start AdMob App Open ad for the application.
///
/// Strict behavior guarantees:
/// - **Single ad slot only:** Loads and displays at most ONE App Open ad per
///   process launch (never on route navigation, theme switches, widget
///   rebuilds, or screen rotations).
/// - **Non-blocking & offline-safe:** Never blocks startup, never throws out
///   of [initializeAndShowOnceOnAppOpen], and silently ignores SDK or network
///   failures.
/// - **No late mid-chat interruption:** If an ad arrives after
///   [maxColdStartShowDelay] (default 8 seconds) or while the app is not in
///   the foreground, it is disposed silently without being shown.
/// - **Android-only execution:** Non-Android platforms (including web and
///   desktop/CI test runners) exit cleanly without invoking MobileAds.
class AppOpenAdManager {
  /// Creates an [AppOpenAdManager] with optional overrides for testing.
  AppOpenAdManager({
    bool Function()? isSupportedPlatform,
    bool Function()? isAppInForeground,
    DateTime Function()? now,
    String? adUnitId,
    Duration maxColdStartShowDelay = defaultMaxColdStartShowDelay,
    Duration initTimeout = defaultInitTimeout,
    InitializeMobileAdsCallback? initializeMobileAds,
    LoadAppOpenAdCallback? loadAppOpenAd,
  })  : _isSupportedPlatform =
            isSupportedPlatform ?? _defaultIsSupportedPlatform,
        _isAppInForeground = isAppInForeground ?? _defaultIsAppInForeground,
        _now = now ?? DateTime.now,
        _adUnitId = adUnitId,
        _maxColdStartShowDelay = maxColdStartShowDelay,
        _initTimeout = initTimeout,
        _initializeMobileAds =
            initializeMobileAds ?? _defaultInitializeMobileAds,
        _loadAppOpenAd = loadAppOpenAd ?? _defaultLoadAppOpenAd;

  /// Timeout applied to SDK initialization and native load invocation so
  /// offline or degraded Play Services environments never hang.
  static const Duration defaultInitTimeout = Duration(seconds: 6);

  /// Maximum elapsed duration after cold start during which a loaded App Open
  /// ad may be presented. Ads arriving later are disposed silently so they
  /// never interrupt active chatting.
  static const Duration defaultMaxColdStartShowDelay = Duration(seconds: 8);

  final bool Function() _isSupportedPlatform;
  final bool Function() _isAppInForeground;
  final DateTime Function() _now;
  final String? _adUnitId;
  final Duration _maxColdStartShowDelay;
  final Duration _initTimeout;
  final InitializeMobileAdsCallback _initializeMobileAds;
  final LoadAppOpenAdCallback _loadAppOpenAd;

  bool _hasAttemptedColdStartShow = false;
  bool _hasShownForThisLaunch = false;
  bool _isShowing = false;
  bool _isDisposed = false;
  DateTime? _launchAttemptedAt;
  AppOpenAd? _loadedAd;

  /// Whether cold-start App Open initialization has already been triggered for
  /// this app launch.
  bool get hasAttemptedColdStartShow => _hasAttemptedColdStartShow;

  /// Whether an App Open ad has been shown for this app launch.
  bool get hasShownForThisLaunch => _hasShownForThisLaunch;

  /// Whether an App Open ad is currently being displayed full-screen.
  bool get isShowing => _isShowing;

  /// Maximum allowed delay after launch before a loaded ad is discarded
  /// silently instead of interrupting the user.
  Duration get maxColdStartShowDelay => _maxColdStartShowDelay;

  /// Initializes MobileAds and attempts to load and display the App Open ad at
  /// most once per app launch.
  ///
  /// Safe to call repeatedly across widget rebuilds, route transitions, theme
  /// changes, or screen rotations: subsequent calls return immediately without
  /// loading or showing another ad.
  Future<void> initializeAndShowOnceOnAppOpen() async {
    if (_hasAttemptedColdStartShow || _isDisposed) {
      return;
    }

    _hasAttemptedColdStartShow = true;
    _launchAttemptedAt = _now();

    if (!_isSupportedPlatform()) {
      return;
    }

    final String resolvedAdUnitId =
        (_adUnitId ?? AppConfig.androidAppOpenAdUnitId).trim();
    if (resolvedAdUnitId.isEmpty) {
      return;
    }

    try {
      await _initializeMobileAds().timeout(_initTimeout);
    } catch (_) {
      return;
    }

    if (_isDisposed || _hasExceededColdStartWindow()) {
      return;
    }

    try {
      await _loadAppOpenAd(
        adUnitId: resolvedAdUnitId,
        onAdLoaded: _handleAdLoaded,
        onAdFailedToLoad: _handleAdFailedToLoad,
      ).timeout(_initTimeout);
    } catch (_) {
      _clearTransientState();
    }
  }

  /// Disposes any loaded, unshown ad and prevents future callbacks from
  /// showing an ad after this manager has been disposed.
  void dispose() {
    _isDisposed = true;
    _isShowing = false;
    final AppOpenAd? ad = _loadedAd;
    _loadedAd = null;
    if (ad != null) {
      unawaited(_safeDisposeAd(ad));
    }
  }

  void _handleAdLoaded(AppOpenAd ad) {
    if (_isDisposed ||
        _hasShownForThisLaunch ||
        _isShowing ||
        _hasExceededColdStartWindow() ||
        !_isAppInForeground()) {
      unawaited(_safeDisposeAd(ad));
      return;
    }

    _hasShownForThisLaunch = true;
    _isShowing = true;
    _loadedAd = ad;

    ad.fullScreenContentCallback = FullScreenContentCallback<AppOpenAd>(
      onAdShowedFullScreenContent: (AppOpenAd shownAd) {
        _isShowing = true;
      },
      onAdDismissedFullScreenContent: (AppOpenAd dismissedAd) {
        _isShowing = false;
        if (identical(_loadedAd, dismissedAd)) {
          _loadedAd = null;
        }
        unawaited(_safeDisposeAd(dismissedAd));
      },
      onAdFailedToShowFullScreenContent: (AppOpenAd failedAd, AdError error) {
        _isShowing = false;
        if (identical(_loadedAd, failedAd)) {
          _loadedAd = null;
        }
        unawaited(_safeDisposeAd(failedAd));
      },
    );

    unawaited(_showAdSafely(ad));
  }

  void _handleAdFailedToLoad(LoadAdError error) {
    _clearTransientState();
  }

  Future<void> _showAdSafely(AppOpenAd ad) async {
    try {
      await ad.show();
    } catch (_) {
      _isShowing = false;
      if (identical(_loadedAd, ad)) {
        _loadedAd = null;
      }
      await _safeDisposeAd(ad);
    }
  }

  Future<void> _safeDisposeAd(AppOpenAd ad) async {
    try {
      await ad.dispose();
    } catch (_) {
      // Silently ignore disposal errors so the user experience is unaffected.
    }
  }

  bool _hasExceededColdStartWindow() {
    final DateTime? startedAt = _launchAttemptedAt;
    if (startedAt == null) {
      return true;
    }
    final Duration elapsed = _now().difference(startedAt);
    return elapsed > _maxColdStartShowDelay;
  }

  void _clearTransientState() {
    _isShowing = false;
  }

  static bool _defaultIsSupportedPlatform() {
    return !kIsWeb && Platform.isAndroid;
  }

  static bool _defaultIsAppInForeground() {
    try {
      final AppLifecycleState? state = WidgetsBinding.instance.lifecycleState;
      return state == null || state == AppLifecycleState.resumed;
    } catch (_) {
      return true;
    }
  }

  static Future<void> _defaultInitializeMobileAds() async {
    await MobileAds.instance.initialize();
  }

  static Future<void> _defaultLoadAppOpenAd({
    required String adUnitId,
    required void Function(AppOpenAd ad) onAdLoaded,
    required void Function(LoadAdError error) onAdFailedToLoad,
  }) {
    return AppOpenAd.load(
      adUnitId: adUnitId,
      request: const AdRequest(),
      adLoadCallback: AppOpenAdLoadCallback(
        onAdLoaded: onAdLoaded,
        onAdFailedToLoad: onAdFailedToLoad,
      ),
    );
  }
}

/// Process-scoped Riverpod singleton exposing [AppOpenAdManager] so the single
/// cold-start App Open ad guard survives widget rebuilds, route navigation,
/// theme toggles, and screen rotations.
final Provider<AppOpenAdManager> appOpenAdManagerProvider =
    Provider<AppOpenAdManager>(
  (Ref ref) {
    final AppOpenAdManager manager = AppOpenAdManager();
    ref.onDispose(manager.dispose);
    return manager;
  },
);
