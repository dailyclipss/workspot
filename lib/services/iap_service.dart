import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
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

const String _iapVerifyUrl =
    'https://erlguuogmrgyhuhbecny.supabase.co/functions/v1/iap-verify';

enum IapResult { granted, cancelled, pending, unavailable, failed }

/// Sends a StoreKit transaction ID (and the target listing for VIP) to the
/// server. Returns true only when the server confirmed the grant.
typedef IapVerifier = Future<bool> Function(String transactionId, String? jobId);

Future<bool> verifyWithServer(String transactionId, String? jobId) async {
  final session = Supabase.instance.client.auth.currentSession;
  if (session == null) return false;
  final response = await http
      .post(
        Uri.parse(_iapVerifyUrl),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${session.accessToken}',
        },
        body: jsonEncode({
          'transactionId': transactionId,
          if (jobId != null) 'jobId': jobId,
        }),
      )
      .timeout(const Duration(seconds: 30));
  return response.statusCode >= 200 && response.statusCode < 300;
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

/// Apple in-app purchases (iOS only).
class IapService {
  IapService({InAppPurchase? iap, IapVerifier? verifier})
      : _iap = iap ?? InAppPurchase.instance,
        _verifier = verifier ?? verifyWithServer;

  static final IapService instance = IapService();

  final InAppPurchase _iap;
  final IapVerifier _verifier;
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
      final param = Sk2PurchaseParam(
        productDetails: product,
        applicationUserName: userId.toLowerCase(),
      );
      final started = product.id == kRemoveAdsProductId
          ? await _iap.buyNonConsumable(purchaseParam: param)
          : await _iap.buyConsumable(purchaseParam: param);
      if (!started) _finish(IapResult.failed);
    } catch (_) {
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
          await _clearPendingJob(p.productID);
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
          _finish(IapResult.failed);
        case IapAction.verify:
          final id = p.purchaseID;
          var ok = false;
          if (id != null && id.isNotEmpty) {
            try {
              ok = await _verifier(id, await _pendingJob(p.productID));
            } catch (_) {}
          }
          // Only finish (consume) the transaction after the server granted
          // it; otherwise StoreKit re-delivers it for another try.
          if (ok) {
            await _clearPendingJob(p.productID);
            if (p.pendingCompletePurchase) await _iap.completePurchase(p);
            unawaited(PerksService.instance.refresh());
          }
          _finish(ok ? IapResult.granted : IapResult.failed);
      }
    }
  }

  void _finish(IapResult result) {
    final c = _active;
    _active = null;
    if (c != null && !c.isCompleted) c.complete(result);
  }
}
