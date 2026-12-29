import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/app_language.dart';
import '../widgets/fade_slide_in.dart';
import '../services/iap_service.dart';
import '../services/perks_service.dart';
import '../widgets/ad_banner.dart';

/// Packages: listing packs, VIP (30 days, for one listing) and "no ads".
/// Prices and names come from the store (App Store / Google Play); the server decides what each
/// purchase grants. Only products the store returns are shown.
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
        final detail = lastIapError;
        final message = appLang.translate('store_failed');
        _snack(detail == null ? message : '$message ($detail)');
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

  IconData _iconFor(String id) {
    switch (id) {
      case kListingStandardProductId:
        return Icons.add_business_rounded;
      case kListingPack3ProductId:
        return Icons.layers_rounded;
      case kListingPack10ProductId:
        return Icons.inventory_2_rounded;
      case kVip30ProductId:
        return CupertinoIcons.star_fill;
      case kRemoveAdsProductId:
        return Icons.block_rounded;
      default:
        return CupertinoIcons.bag_fill;
    }
  }

  Widget _tile(ProductDetails p) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final owned =
        p.id == kRemoveAdsProductId && PerksService.instance.noAds.value;
    final isVip = p.id == kVip30ProductId;
    final accent = isVip ? const Color(0xFFF59E0B) : scheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(_iconFor(p.id), color: accent, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.title,
                      style: text.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (p.description.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        p.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (owned)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withOpacity(0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    appLang.translate('store_active'),
                    style: const TextStyle(
                      color: Color(0xFF059669),
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                )
              else
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  onPressed: _busy ? null : () => _buy(p),
                  child: Text(p.price),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _balanceCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF007AFF), Color(0xFF1D4ED8)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF007AFF).withOpacity(0.28),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.18),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.layers_rounded,
                color: Colors.white, size: 26),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  appLang.translate('store_balance'),
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.85),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$_credits',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      bottomNavigationBar: const AdBannerBar(),
      appBar: AppBar(title: Text(appLang.translate('store_title'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator.adaptive())
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _balanceCard(),
                      const SizedBox(height: 20),
                      if (_products.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Text(appLang.translate('store_empty'),
                              textAlign: TextAlign.center),
                        )
                      else
                        for (var i = 0; i < _products.length; i++)
                          FadeSlideIn(index: i, child: _tile(_products[i])),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: _busy ? null : _restore,
                        icon: const Icon(CupertinoIcons.arrow_counterclockwise, size: 18),
                        label: Text(appLang.translate('store_restore')),
                      ),
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          TextButton(
                            onPressed: () =>
                                Navigator.of(context).pushNamed('/terms'),
                            child: Text(appLang.translate('store_terms')),
                          ),
                          TextButton(
                            onPressed: () =>
                                Navigator.of(context).pushNamed('/privacy'),
                            child: Text(appLang.translate('store_privacy')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
