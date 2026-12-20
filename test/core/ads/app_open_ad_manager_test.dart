import 'package:byok_ai_chat/core/ads/app_open_ad_manager.dart';
import 'package:byok_ai_chat/core/config/app_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

class _FakeAppOpenAd extends Fake implements AppOpenAd {
  @override
  String get adUnitId => AppConfig.testAndroidAppOpenAdUnitId;

  @override
  FullScreenContentCallback<AppOpenAd>? fullScreenContentCallback;

  int showCallCount = 0;
  int disposeCallCount = 0;

  @override
  Future<void> show() async {
    showCallCount += 1;
    fullScreenContentCallback?.onAdShowedFullScreenContent?.call(this);
  }

  @override
  Future<void> dispose() async {
    disposeCallCount += 1;
  }
}

void main() {
  group('AppOpenAdManager', () {
    test(
      'loads and shows exactly one ad within the cold-start window',
      () async {
        DateTime currentTime = DateTime.utc(2026, 1, 1, 12);
        int initCallCount = 0;
        int loadCallCount = 0;
        String? requestedAdUnitId;
        final _FakeAppOpenAd fakeAd = _FakeAppOpenAd();

        final AppOpenAdManager manager = AppOpenAdManager(
          isSupportedPlatform: () => true,
          isAppInForeground: () => true,
          now: () => currentTime,
          initializeMobileAds: () async {
            initCallCount += 1;
          },
          loadAppOpenAd: ({
            required String adUnitId,
            required void Function(AppOpenAd ad) onAdLoaded,
            required void Function(LoadAdError error) onAdFailedToLoad,
          }) async {
            loadCallCount += 1;
            requestedAdUnitId = adUnitId;
            currentTime = currentTime.add(const Duration(seconds: 2));
            onAdLoaded(fakeAd);
          },
        );
        addTearDown(manager.dispose);

        await manager.initializeAndShowOnceOnAppOpen();
        await Future<void>.delayed(Duration.zero);

        expect(initCallCount, 1);
        expect(loadCallCount, 1);
        expect(requestedAdUnitId, AppConfig.testAndroidAppOpenAdUnitId);
        expect(fakeAd.showCallCount, 1);
        expect(manager.hasAttemptedColdStartShow, isTrue);
        expect(manager.hasShownForThisLaunch, isTrue);
        expect(manager.isShowing, isTrue);

        fakeAd.fullScreenContentCallback?.onAdDismissedFullScreenContent
            ?.call(fakeAd);
        await Future<void>.delayed(Duration.zero);

        expect(manager.isShowing, isFalse);
        expect(fakeAd.disposeCallCount, 1);
      },
    );

    test(
      'ignores repeated calls from rebuilds, rotations, or route changes',
      () async {
        final DateTime fixedTime = DateTime.utc(2026, 1, 1, 12);
        int initCallCount = 0;
        int loadCallCount = 0;
        final _FakeAppOpenAd firstAd = _FakeAppOpenAd();

        final AppOpenAdManager manager = AppOpenAdManager(
          isSupportedPlatform: () => true,
          isAppInForeground: () => true,
          now: () => fixedTime,
          initializeMobileAds: () async {
            initCallCount += 1;
          },
          loadAppOpenAd: ({
            required String adUnitId,
            required void Function(AppOpenAd ad) onAdLoaded,
            required void Function(LoadAdError error) onAdFailedToLoad,
          }) async {
            loadCallCount += 1;
            onAdLoaded(firstAd);
          },
        );
        addTearDown(manager.dispose);

        await manager.initializeAndShowOnceOnAppOpen();
        await Future<void>.delayed(Duration.zero);
        firstAd.fullScreenContentCallback?.onAdDismissedFullScreenContent
            ?.call(firstAd);
        await Future<void>.delayed(Duration.zero);

        await manager.initializeAndShowOnceOnAppOpen();
        await manager.initializeAndShowOnceOnAppOpen();
        await manager.initializeAndShowOnceOnAppOpen();
        await Future<void>.delayed(Duration.zero);

        expect(initCallCount, 1);
        expect(loadCallCount, 1);
        expect(firstAd.showCallCount, 1);
        expect(manager.hasShownForThisLaunch, isTrue);
        expect(manager.isShowing, isFalse);
      },
    );

    test(
      'completes cleanly without throwing when ad load fails via callback',
      () async {
        final AppOpenAdManager manager = AppOpenAdManager(
          isSupportedPlatform: () => true,
          isAppInForeground: () => true,
          now: () => DateTime.utc(2026, 1, 1, 12),
          initializeMobileAds: () async {},
          loadAppOpenAd: ({
            required String adUnitId,
            required void Function(AppOpenAd ad) onAdLoaded,
            required void Function(LoadAdError error) onAdFailedToLoad,
          }) async {
            onAdFailedToLoad(
              LoadAdError(
                2,
                'com.google.android.gms.ads',
                'Offline network error',
                null,
              ),
            );
          },
        );
        addTearDown(manager.dispose);

        await expectLater(
          manager.initializeAndShowOnceOnAppOpen(),
          completes,
        );
        expect(manager.hasAttemptedColdStartShow, isTrue);
        expect(manager.hasShownForThisLaunch, isFalse);
        expect(manager.isShowing, isFalse);
      },
    );

    test(
      'completes cleanly without throwing when SDK init or ad load throws',
      () async {
        final AppOpenAdManager loadThrowsManager = AppOpenAdManager(
          isSupportedPlatform: () => true,
          isAppInForeground: () => true,
          now: () => DateTime.utc(2026, 1, 1, 12),
          initializeMobileAds: () async {},
          loadAppOpenAd: ({
            required String adUnitId,
            required void Function(AppOpenAd ad) onAdLoaded,
            required void Function(LoadAdError error) onAdFailedToLoad,
          }) async {
            throw StateError('Offline platform failure');
          },
        );
        addTearDown(loadThrowsManager.dispose);

        await expectLater(
          loadThrowsManager.initializeAndShowOnceOnAppOpen(),
          completes,
        );
        expect(loadThrowsManager.hasAttemptedColdStartShow, isTrue);
        expect(loadThrowsManager.hasShownForThisLaunch, isFalse);
        expect(loadThrowsManager.isShowing, isFalse);

        final AppOpenAdManager initThrowsManager = AppOpenAdManager(
          isSupportedPlatform: () => true,
          isAppInForeground: () => true,
          now: () => DateTime.utc(2026, 1, 1, 12),
          initializeMobileAds: () async {
            throw StateError('MobileAds init failed offline');
          },
          loadAppOpenAd: ({
            required String adUnitId,
            required void Function(AppOpenAd ad) onAdLoaded,
            required void Function(LoadAdError error) onAdFailedToLoad,
          }) async {
            fail('loadAppOpenAd must not be called when SDK init fails');
          },
        );
        addTearDown(initThrowsManager.dispose);

        await expectLater(
          initThrowsManager.initializeAndShowOnceOnAppOpen(),
          completes,
        );
        expect(initThrowsManager.hasAttemptedColdStartShow, isTrue);
        expect(initThrowsManager.hasShownForThisLaunch, isFalse);
        expect(initThrowsManager.isShowing, isFalse);
      },
    );

    test(
      'silently disposes late ads arriving past maxColdStartShowDelay',
      () async {
        DateTime currentTime = DateTime.utc(2026, 1, 1, 12);
        void Function(AppOpenAd ad)? capturedOnAdLoaded;
        final _FakeAppOpenAd lateAd = _FakeAppOpenAd();

        final AppOpenAdManager manager = AppOpenAdManager(
          isSupportedPlatform: () => true,
          isAppInForeground: () => true,
          now: () => currentTime,
          maxColdStartShowDelay: const Duration(seconds: 8),
          initializeMobileAds: () async {},
          loadAppOpenAd: ({
            required String adUnitId,
            required void Function(AppOpenAd ad) onAdLoaded,
            required void Function(LoadAdError error) onAdFailedToLoad,
          }) async {
            capturedOnAdLoaded = onAdLoaded;
          },
        );
        addTearDown(manager.dispose);

        await manager.initializeAndShowOnceOnAppOpen();
        expect(manager.maxColdStartShowDelay, const Duration(seconds: 8));
        expect(capturedOnAdLoaded, isNotNull);

        currentTime = currentTime.add(const Duration(seconds: 9));
        capturedOnAdLoaded!(lateAd);
        await Future<void>.delayed(Duration.zero);

        expect(lateAd.showCallCount, 0);
        expect(lateAd.disposeCallCount, 1);
        expect(manager.hasShownForThisLaunch, isFalse);
        expect(manager.isShowing, isFalse);
      },
    );

    test(
      'AppConfig.androidAppOpenAdUnitId defaults to Google official test ID',
      () {
        expect(AppConfig.useTestAds, isTrue);
        expect(
          AppConfig.testAndroidAppOpenAdUnitId,
          'ca-app-pub-3940256099942544/9257395921',
        );
        expect(
          AppConfig.androidAppOpenAdUnitId,
          'ca-app-pub-3940256099942544/9257395921',
        );
        expect(
          AppConfig.resolveAndroidAppOpenAdUnitId(
            useTestAds: false,
            productionAdUnitId: 'REPLACE_WITH_YOUR_ADMOB_APP_OPEN_AD_UNIT_ID',
          ),
          AppConfig.testAndroidAppOpenAdUnitId,
        );
        expect(
          AppConfig.resolveAndroidAppOpenAdUnitId(
            useTestAds: false,
            productionAdUnitId: 'ca-app-pub-1234567890123456/0987654321',
          ),
          'ca-app-pub-1234567890123456/0987654321',
        );
      },
    );
  });
}
