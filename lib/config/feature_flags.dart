import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

bool get paidListingsEnabled => paidListingsEnabledForPlatform(kIsWeb);

bool paidListingsEnabledForPlatform(bool isWeb) => isWeb;

/// Apple in-app purchase of listing credits (iOS only). Off until the server
/// migration, `iap-verify` deployment and the App Store Connect product exist.
const bool kIapListingsRollout = false;

bool get iapListingsEnabled =>
    iapListingsEnabledForPlatform(kIsWeb, defaultTargetPlatform);

bool iapListingsEnabledForPlatform(bool isWeb, TargetPlatform platform) =>
    kIapListingsRollout && !isWeb && platform == TargetPlatform.iOS;
