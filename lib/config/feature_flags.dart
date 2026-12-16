import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

bool get paidListingsEnabled => paidListingsEnabledForPlatform(kIsWeb);

bool paidListingsEnabledForPlatform(bool isWeb) => isWeb;

/// In-app purchase of listing credits (App Store on iOS, Google Play on Android). Off until the server
/// migration, `iap-verify` deployment and the App Store Connect product exist.
const bool kIapListingsRollout = true;

bool get iapListingsEnabled =>
    iapListingsEnabledForPlatform(kIsWeb, defaultTargetPlatform);

bool iapListingsEnabledForPlatform(bool isWeb, TargetPlatform platform) =>
    kIapListingsRollout &&
    !isWeb &&
    (platform == TargetPlatform.iOS || platform == TargetPlatform.android);
