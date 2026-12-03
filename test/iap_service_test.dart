import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:workspot/services/iap_service.dart';

void main() {
  group('actionForStatus', () {
    test('purchased and restored are verified by the server', () {
      expect(actionForStatus(PurchaseStatus.purchased), IapAction.verify);
      expect(actionForStatus(PurchaseStatus.restored), IapAction.verify);
    });
    test('pending waits, canceled cancels, error fails', () {
      expect(actionForStatus(PurchaseStatus.pending), IapAction.wait);
      expect(actionForStatus(PurchaseStatus.canceled), IapAction.cancel);
      expect(actionForStatus(PurchaseStatus.error), IapAction.fail);
    });
  });

  test('product id matches the server-side product', () {
    expect(kListingStandardProductId, 'az.workspot.app.listing_standard');
  });

  test('catalog ids and which products need a listing', () {
    expect(kAllProductIds, [
      'az.workspot.app.listing_standard',
      'az.workspot.app.listing_pack_3',
      'az.workspot.app.listing_pack_10',
      'az.workspot.app.vip_30d',
      'az.workspot.app.remove_ads',
    ]);
    expect(productNeedsJob(kVip30ProductId), isTrue);
    expect(productNeedsJob(kListingPack3ProductId), isFalse);
    expect(productNeedsJob(kRemoveAdsProductId), isFalse);
  });
}
