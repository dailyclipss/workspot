import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Account perks bought through in-app purchases. The server is the only
/// writer (`claim_iap_product`); the app only reads its own rows.
class PerksService {
  PerksService._();
  static final PerksService instance = PerksService._();

  /// True when the signed-in user bought "Reklamsız" (no ads).
  final ValueNotifier<bool> noAds = ValueNotifier<bool>(false);

  SupabaseClient get _client => Supabase.instance.client;

  Future<void> refresh() async {
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) {
        noAds.value = false;
        return;
      }
      final row = await _client
          .from('user_perks')
          .select('no_ads')
          .eq('user_id', userId)
          .maybeSingle();
      noAds.value = row?['no_ads'] == true;
    } catch (error) {
      // Table missing or offline: keep the current value (ads stay on).
      debugPrint('Perks refresh failed: $error');
    }
  }

  /// Number of unused listing credits for the signed-in user.
  Future<int> availableListingCredits() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return 0;
    final rows = await _client
        .from('listing_entitlements')
        .select('id')
        .eq('user_id', userId)
        .eq('status', 'available');
    return (rows as List).length;
  }
}
