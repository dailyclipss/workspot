import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// Self-contained AdMob banner.
///
/// It owns its [BannerAd] (create, load, dispose), so no other screen state can
/// leave an ad half-attached to the widget tree. Its height is reserved from the
/// very first frame, so the map above never resizes when the ad finishes
/// loading. If the ad fails to load, the reserved space is released.
class AdBannerBar extends StatefulWidget {
  const AdBannerBar({super.key, required this.adUnitId});

  final String adUnitId;

  @override
  State<AdBannerBar> createState() => _AdBannerBarState();
}

class _AdBannerBarState extends State<AdBannerBar> {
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
