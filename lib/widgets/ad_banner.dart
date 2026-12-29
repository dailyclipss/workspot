import 'package:flutter/foundation.dart'
    show kIsWeb, kDebugMode, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../services/perks_service.dart';

/// Bottom banner slot used on every screen that shows ads.
///
/// Renders nothing on web and for users who bought "Reklamsız". Otherwise it
/// reserves the banner height from the first frame (see [_AdBannerLoader]).
class AdBannerBar extends StatelessWidget {
  const AdBannerBar({super.key});

  static const String _iosUnitId = 'ca-app-pub-7785740776753328/4600628474';
  static const String _androidUnitId = 'ca-app-pub-7785740776753328/9702655531';
  // Google's official test banners (debug builds must never show real ads).
  static const String _iosTestUnitId = 'ca-app-pub-3940256099942544/2934735716';
  static const String _androidTestUnitId =
      'ca-app-pub-3940256099942544/6300978111';

  static String get adUnitId {
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    if (kDebugMode) return isAndroid ? _androidTestUnitId : _iosTestUnitId;
    return isAndroid ? _androidUnitId : _iosUnitId;
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: PerksService.instance.noAds,
      builder: (context, noAds, _) =>
          noAds ? const SizedBox.shrink() : _AdBannerLoader(adUnitId: adUnitId),
    );
  }
}

/// Self-contained AdMob banner loader.
///
/// It owns its [BannerAd] (create, load, dispose), so no other screen state can
/// leave an ad half-attached to the widget tree. Its height is reserved from the
/// very first frame, so the map above never resizes when the ad finishes
/// loading. If the ad fails to load, the reserved space is released.
class _AdBannerLoader extends StatefulWidget {
  const _AdBannerLoader({required this.adUnitId});

  final String adUnitId;

  @override
  State<_AdBannerLoader> createState() => _AdBannerLoaderState();
}

class _AdBannerLoaderState extends State<_AdBannerLoader> {
  BannerAd? _ad;
  bool _loaded = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    final ad = BannerAd(
      adUnitId: widget.adUnitId,
      request: const AdRequest(),
      size: AdSize.banner,
      listener: BannerAdListener(
        onAdLoaded: (loaded) {
          if (!mounted) {
            loaded.dispose();
            return;
          }
          setState(() => _loaded = true);
        },
        onAdFailedToLoad: (failed, error) {
          debugPrint('AdMob banner failed: ${error.message} '
              '(code: ${error.code}, domain: ${error.domain})');
          failed.dispose();
          if (!mounted) return;
          setState(() {
            _ad = null;
            _loaded = false;
            _failed = true;
          });
        },
      ),
    );
    _ad = ad;
    ad.load();
  }

  @override
  void dispose() {
    _ad?.dispose();
    _ad = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const SizedBox.shrink();
    final ad = _ad;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: AdSize.banner.height.toDouble(),
        width: double.infinity,
        child: (ad != null && _loaded)
            ? Center(
                child: SizedBox(
                  width: ad.size.width.toDouble(),
                  height: ad.size.height.toDouble(),
                  child: AdWidget(ad: ad),
                ),
              )
            : null,
      ),
    );
  }
}
