import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Apple consumable that grants one standard listing credit.
const String kListingStandardProductId = 'az.workspot.app.listing_standard';

const String _iapVerifyUrl =
    'https://erlguuogmrgyhuhbecny.supabase.co/functions/v1/iap-verify';

enum IapResult { granted, cancelled, pending, unavailable, failed }

/// Sends a StoreKit transaction ID to the server for verification.
/// Returns true only when the server confirmed (or already holds) the credit.
typedef IapVerifier = Future<bool> Function(String transactionId);

/// Default verifier: POST {"transactionId"} to the `iap-verify` Edge Function.
/// The client never grants anything itself; the server checks the signed
/// transaction with Apple and matches `appAccountToken` to the user.
Future<bool> verifyWithServer(String transactionId) async {
  final session = Supabase.instance.client.auth.currentSession;
  if (session == null) return false;
  final response = await http
      .post(
        Uri.parse(_iapVerifyUrl),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${session.accessToken}',
        },
        body: jsonEncode({'transactionId': transactionId}),
      )
      .timeout(const Duration(seconds: 30));
  if (response.statusCode >= 200 && response.statusCode < 300) return true;
  // 409 transaction_already_claimed by THIS user is reported as success by the
  // server; any other 4xx/5xx means the credit was not granted.
  return false;
}

/// Pure decision helper (unit-tested): which purchase states mean the server
/// must be asked, and which finish the flow without a claim.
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

/// Apple in-app purchase flow for listing credits (iOS only).
class IapService {
  IapService({InAppPurchase? iap, IapVerifier? verifier})
      : _iap = iap ?? InAppPurchase.instance,
        _verifier = verifier ?? verifyWithServer;

  static final IapService instance = IapService();

  final InAppPurchase _iap;
  final IapVerifier _verifier;
  StreamSubscription<List<PurchaseDetails>>? _sub;
  Completer<IapResult>? _active;

  /// Start listening for transaction updates. Call once after login so that
  /// interrupted purchases are completed on next launch.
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

  /// Buys one listing credit for [userId] (must be the Supabase user UUID; it
  /// is sent as StoreKit `appAccountToken`, which the server requires).
  Future<IapResult> buyListingCredit(String userId) async {
    if (_active != null) return IapResult.pending;
    if (!await _iap.isAvailable()) return IapResult.unavailable;
    final details = await _iap.queryProductDetails({kListingStandardProductId});
    if (details.productDetails.isEmpty) return IapResult.unavailable;

    start();
    final completer = _active = Completer<IapResult>();
    try {
      final started = await _iap.buyConsumable(
        purchaseParam: Sk2PurchaseParam(
          productDetails: details.productDetails.first,
          // in_app_purchase_storekit forwards applicationUserName to StoreKit 2
          // as the appAccountToken, which must be the user UUID.
          applicationUserName: userId.toLowerCase(),
        ),
      );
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

  Future<void> _onUpdates(List<PurchaseDetails> updates) async {
    for (final p in updates) {
      if (p.productID != kListingStandardProductId) continue;
      switch (actionForStatus(p.status)) {
        case IapAction.wait:
          break;
        case IapAction.cancel:
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
          _finish(IapResult.cancelled);
        case IapAction.fail:
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
          _finish(IapResult.failed);
        case IapAction.verify:
          final id = p.purchaseID;
          var ok = false;
          if (id != null && id.isNotEmpty) {
            try {
              ok = await _verifier(id);
            } catch (_) {}
          }
          // Only finish (consume) the transaction after the server granted
          // the credit; otherwise StoreKit re-delivers it for another try.
          if (ok && p.pendingCompletePurchase) await _iap.completePurchase(p);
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
