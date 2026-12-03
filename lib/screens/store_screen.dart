import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/app_language.dart';
import '../services/iap_service.dart';
import '../services/perks_service.dart';

/// Packages: listing packs, VIP (30 days, for one listing) and "no ads".
/// Prices and names come from the App Store; the server decides what each
/// purchase grants. Only products Apple returns are shown.
class StoreScreen extends StatefulWidget {
  const StoreScreen({super.key});

  @override
  State<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends State<StoreScreen> {
  List<ProductDetails> _products = const [];
  int _credits = 0;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    PerksService.instance.noAds.addListener(_onPerksChanged);
    _load();
  }

  @override
  void dispose() {
    PerksService.instance.noAds.removeListener(_onPerksChanged);
    super.dispose();
  }

  void _onPerksChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    List<ProductDetails> products = const [];
    var credits = 0;
    try {
      products = await IapService.instance.loadProducts();
    } catch (_) {}
    try {
      credits = await PerksService.instance.availableListingCredits();
    } catch (_) {}
    await PerksService.instance.refresh();
    if (!mounted) return;
    setState(() {
      _products = products;
      _credits = credits;
      _loading = false;
    });
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _buy(ProductDetails product) async {
    if (_busy) return;
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) {
      _snack(appLang.translate('pj_login_required'));
      return;
    }

    String? jobId;
    if (productNeedsJob(product.id)) {
      jobId = await _pickListing();
      if (jobId == null) return;
    }

    setState(() => _busy = true);
    final result = await IapService.instance.buy(product, userId, jobId: jobId);
    if (!mounted) return;
    setState(() => _busy = false);
    switch (result) {
      case IapResult.granted:
        _snack(appLang.translate('store_success'));
        await _load();
      case IapResult.cancelled:
        break;
      case IapResult.pending:
        _snack(appLang.translate('store_pending'));
      case IapResult.unavailable:
      case IapResult.failed:
        _snack(appLang.translate('store_failed'));
    }
  }

  /// Lets the user choose which of their listings becomes VIP.
  Future<String?> _pickListing() async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return null;
    List<Map<String, dynamic>> jobs;
    try {
      final rows = await Supabase.instance.client
          .from('jobs')
          .select('id, title, business_name, ad_status')
          .eq('user_id', userId)
          .not('ad_status', 'in', '(rejected,deleted,expired)')
          .order('created_at', ascending: false);
      jobs = List<Map<String, dynamic>>.from(rows as List);
    } catch (_) {
      _snack(appLang.translate('store_failed'));
      return null;
    }
    if (!mounted) return null;
    if (jobs.isEmpty) {
      _snack(appLang.translate('store_vip_no_jobs'));
      return null;
    }
    return showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                appLang.translate('store_vip_pick'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
            for (final job in jobs)
              ListTile(
                title: Text(job['title']?.toString() ?? ''),
                subtitle: Text(job['business_name']?.toString() ?? ''),
                onTap: () => Navigator.of(ctx).pop(job['id']?.toString()),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _restore() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await IapService.instance.restorePurchases();
      await Future<void>.delayed(const Duration(seconds: 4));
      await PerksService.instance.refresh();
      _snack(appLang.translate('store_restored'));
    } catch (_) {
      _snack(appLang.translate('store_failed'));
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _tile(ProductDetails p) {
    final owned =
        p.id == kRemoveAdsProductId && PerksService.instance.noAds.value;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        title: Text(p.title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(p.description),
        trailing: owned
            ? Text(appLang.translate('store_active'),
                style: const TextStyle(
                    color: Colors.green, fontWeight: FontWeight.bold))
            : FilledButton(
                onPressed: _busy ? null : () => _buy(p),
                child: Text(p.price),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(appLang.translate('store_title'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    '${appLang.translate('store_balance')}: $_credits',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 16),
                  if (_products.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Text(appLang.translate('store_empty'),
                          textAlign: TextAlign.center),
                    )
                  else
                    for (final p in _products) _tile(p),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : _restore,
                    child: Text(appLang.translate('store_restore')),
                  ),
                ],
              ),
            ),
    );
  }
}
