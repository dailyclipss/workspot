import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform, kIsWeb;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'perks_service.dart';

const String _prefix = 'az.workspot.app.';

/// Apple product IDs. What each one grants is decided by the server
/// (`iap-verify`), never by the app.
const String kListingStandardProductId = '${_prefix}listing_standard';
const String kListingPack3ProductId = '${_prefix}listing_pack_3';
const String kListingPack10ProductId = '${_prefix}listing_pack_10';
const String kVip30ProductId = '${_prefix}vip_30d';
const String kRemoveAdsProductId = '${_prefix}remove_ads';

/// Display order in the store.
const List<String> kAllProductIds = [
  kListingStandardProductId,
  kListingPack3ProductId,
  kListingPack10ProductId,
  kVip30ProductId,
  kRemoveAdsProductId,
];

const String _iapVerifyGoogleUrl =
    'https://erlguuogmrgyhuhbecny.supabase.co/functions/v1/iap-verify-google';

bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

const String _iapVerifyUrl =
    'https://erlguuogmrgyhuhbecny.supabase.co/functions/v1/iap-verify';

enum IapResult { granted, cancelled, pending, unavailable, failed }

/// Sends a StoreKit transaction ID (and the target listing for VIP) to the
/// server. Returns true only when the server confirmed the grant.
typedef IapVerifier = Future<bool> Function(String transactionId, String? jobId);

/// Google Play variant: sends the purchase token and product id.
typedef IapGoogleVerifier = Future<bool> Function(
  String productId,
  String purchaseToken,
  String? jobId,
);

/// Why the last verification failed (HTTP status and server error code, or
/// `network` / `no_session`). Shown next to the generic error so a failed
/// purchase can be diagnosed; null when nothing failed.
String? lastIapError;

/// Sandbox transactions can take a few seconds to become visible to the App
/// Store Server API, so "not found", server errors and network errors are
/// retried before giving up.
const List<Duration> _verifyRetryDelays = [
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 6),
];

Future<bool> verifyWithServer(String transactionId, String? jobId) =>
    _postVerify(_iapVerifyUrl, {
      'transactionId': transactionId,
      if (jobId != null) 'jobId': jobId,
    });

Future<bool> verifyGoogleWithServer(
  String productId,
  String purchaseToken,
  String? jobId,
) =>
    _postVerify(_iapVerifyGoogleUrl, {
      'productId': productId,
      'purchaseToken': purchaseToken,
      if (jobId != null) 'jobId': jobId,
    });

Future<bool> _postVerify(String url, Map<String, Object> payload) async {
  final session = Supabase.instance.client.auth.currentSession;
  if (session == null) {
    lastIapError = 'no_session';
    return false;
  }
  for (var attempt = 0;; attempt++) {
    int? status;
    try {
      final response = await http
          .post(
            Uri.parse(url),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.accessToken}',
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));
      status = response.statusCode;
      if (status >= 200 && status < 300) {
        lastIapError = null;
        return true;
      }
      var code = '';
      try {
        code = (jsonDecode(response.body) as Map)['error']?.toString() ?? '';
      } catch (_) {}
      lastIapError = code.isEmpty ? '$status' : '$status $code';
    } catch (_) {
      lastIapError = 'network';
    }
    final retryable = status == null || status == 404 || status >= 500;
    if (!retryable || attempt >= _verifyRetryDelays.length) return false;
    await Future<void>.delayed(_verifyRetryDelays[attempt]);
  }
}

/// Pure decision helper (unit-tested).
enum IapAction { verify, wait, cancel, fail }

IapAction actionForStatus(PurchaseStatus status) {
  switch (status) {
    case PurchaseStatus.purchased:
    case PurchaseStatus.restored:
      return IapAction.verify;
    case PurchaseStatus.pending:
      return IapAction.wait;
    case PurchaseStatus.canceled:
      return IapAction.cancel;
    case PurchaseStatus.error:
      return IapAction.fail;
  }
}

/// True for products that must be bought for one specific listing.
bool productNeedsJob(String productId) => productId == kVip30ProductId;

/// In-app purchases: StoreKit on iOS, Google Play Billing on Android.
class IapService {
  IapService({
    InAppPurchase? iap,
    IapVerifier? verifier,
    IapGoogleVerifier? googleVerifier,
  })  : _iap = iap ?? InAppPurchase.instance,
        _verifier = verifier ?? verifyWithServer,
        _googleVerifier = googleVerifier ?? verifyGoogleWithServer;

  static final IapService instance = IapService();

  final InAppPurchase _iap;
  final IapVerifier _verifier;
  final IapGoogleVerifier _googleVerifier;
  StreamSubscription<List<PurchaseDetails>>? _sub;
  Completer<IapResult>? _active;

  /// Start listening for transaction updates. Call once at launch so that
  /// interrupted purchases are completed on the next start.
  void start() {
    _sub ??= _iap.purchaseStream.listen(
      _onUpdates,
      onError: (_) => _finish(IapResult.failed),
    );
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
  }

  /// Products that exist in App Store Connect and are on sale. Anything Apple
  /// does not return is simply not shown.
  Future<List<ProductDetails>> loadProducts() async {
    if (!await _iap.isAvailable()) return const [];
    final response = await _iap.queryProductDetails(kAllProductIds.toSet());
    final list = response.productDetails.toList()
      ..sort((a, b) => kAllProductIds
          .indexOf(a.id)
          .compareTo(kAllProductIds.indexOf(b.id)));
    return list;
  }

  /// Convenience used by the listing form: buys one single-listing credit.
  Future<IapResult> buyListingCredit(String userId) async {
    final products = await loadProducts();
    final match = products.where((p) => p.id == kListingStandardProductId);
    if (match.isEmpty) return IapResult.unavailable;
    return buy(match.first, userId);
  }

  /// [userId] must be the Supabase user UUID (sent as StoreKit
  /// `appAccountToken`, which the server requires). [jobId] is required for VIP.
  Future<IapResult> buy(
    ProductDetails product,
    String userId, {
    String? jobId,
  }) async {
    if (_active != null) return IapResult.pending;
    lastIapError = null;
    if (productNeedsJob(product.id) && jobId == null) return IapResult.failed;

    start();
    if (productNeedsJob(product.id)) {
      // Survives an app restart between payment and server confirmation.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pendingJobKey(product.id), jobId!);
    }

    final completer = _active = Completer<IapResult>();
    try {
      // in_app_purchase_storekit forwards applicationUserName to StoreKit 2
      // as the appAccountToken, which must be the user UUID.
      // Google Play receives it as obfuscatedAccountId; the server requires it
      // to equal the Supabase user id.
      final PurchaseParam param = _isAndroid
          ? GooglePlayPurchaseParam(
              productDetails: product,
              applicationUserName: userId.toLowerCase(),
            )
          : Sk2PurchaseParam(
              productDetails: product,
              applicationUserName: userId.toLowerCase(),
            );
      final started = product.id == kRemoveAdsProductId
          ? await _iap.buyNonConsumable(purchaseParam: param)
          // autoConsume off: consume only after the server granted the item.
          : await _iap.buyConsumable(purchaseParam: param, autoConsume: false);
      if (!started) {
        lastIapError = 'not_started';
        _finish(IapResult.failed);
      }
    } catch (e) {
      lastIapError = 'start_failed ${e.runtimeType}';
      _finish(IapResult.failed);
    }
    return completer.future.timeout(
      const Duration(minutes: 5),
      onTimeout: () {
        _active = null;
        return IapResult.pending;
      },
    );
  }

  /// Re-delivers past non-consumable purchases (Reklamsız) after a reinstall
  /// or on a new device; each one is verified by the server again.
  Future<void> restorePurchases() async {
    start();
    await _iap.restorePurchases();
  }

  static String _pendingJobKey(String productId) => 'iap_pending_job_$productId';

  Future<String?> _pendingJob(String productId) async {
    if (!productNeedsJob(productId)) return null;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_pendingJobKey(productId));
  }

  Future<void> _clearPendingJob(String productId) async {
    if (!productNeedsJob(productId)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pendingJobKey(productId));
  }

  Future<void> _onUpdates(List<PurchaseDetails> updates) async {
    for (final p in updates) {
      if (!kAllProductIds.contains(p.productID)) continue;
      switch (actionForStatus(p.status)) {
        case IapAction.wait:
          break;
        case IapAction.cancel:
          await _clearPendingJob(p.productID);
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
          _finish(IapResult.cancelled);
        case IapAction.fail:
          final detail = '${p.error?.code ?? ''} ${p.error?.message ?? ''}'.trim();
          lastIapError = detail.isEmpty
              ? 'storekit'
              : 'storekit ${detail.length > 70 ? detail.substring(0, 70) : detail}';
          await _clearPendingJob(p.productID);
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
          _finish(IapResult.failed);
        case IapAction.verify:
          final id = p.purchaseID;
          var ok = false;
          if (_isAndroid) {
            final token = p.verificationData.serverVerificationData;
            if (token.isNotEmpty) {
              try {
                ok = await _googleVerifier(
                  p.productID,
                  token,
                  await _pendingJob(p.productID),
                );
              } catch (_) {}
            }
          } else if (id != null && id.isNotEmpty) {
            try {
              ok = await _verifier(id, await _pendingJob(p.productID));
            } catch (_) {}
          }
          // Only finish (consume) the transaction after the server granted
          // it; otherwise StoreKit re-delivers it for another try.
          if (ok) {
            await _clearPendingJob(p.productID);
            await _finishPurchase(p);
            unawaited(PerksService.instance.refresh());
          }
          _finish(ok ? IapResult.granted : IapResult.failed);
      }
    }
  }

  /// iOS: finish the transaction. Android: consume consumables (so they can
  /// be bought again) and acknowledge the non-consumable (Google refunds
  /// unacknowledged purchases after 3 days).
  Future<void> _finishPurchase(PurchaseDetails p) async {
    if (_isAndroid && p.productID != kRemoveAdsProductId) {
      try {
        await _iap
            .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>()
            .consumePurchase(p as GooglePlayPurchaseDetails);
      } catch (_) {}
      return;
    }
    if (p.pendingCompletePurchase) await _iap.completePurchase(p);
  }

  void _finish(IapResult result) {
    final c = _active;
    _active = null;
    if (c != null && !c.isCompleted) c.complete(result);
  }
}
