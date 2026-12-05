import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/app_language.dart';
import '../widgets/fade_slide_in.dart';
import 'add_job_screen.dart';
import 'store_screen.dart';

/// The signed-in user's own listings: status, remaining days, VIP.
class MyListingsScreen extends StatefulWidget {
  const MyListingsScreen({super.key});

  @override
  State<MyListingsScreen> createState() => _MyListingsScreenState();
}

class _MyListingsScreenState extends State<MyListingsScreen> {
  List<Map<String, dynamic>> _jobs = const [];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) {
      setState(() {
        _jobs = const [];
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final rows = await Supabase.instance.client
          .from('jobs')
          .select(
              'id, title, business_name, district, ad_status, is_vip, vip_until, vip_expires_at, expires_at, created_at')
          .eq('user_id', userId)
          .neq('ad_status', 'deleted')
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _jobs = List<Map<String, dynamic>>.from(rows as List);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  DateTime? _date(dynamic value) =>
      value == null ? null : DateTime.tryParse(value.toString())?.toLocal();

  ({String label, Color color}) _status(Map<String, dynamic> job) {
    final status = (job['ad_status'] ?? '').toString().toLowerCase();
    final expiry = _date(job['expires_at']);
    final expired =
        status == 'expired' || (expiry != null && expiry.isBefore(DateTime.now()));
    if (expired) {
      return (
        label: appLang.translate('ml_status_expired'),
        color: const Color(0xFF64748B),
      );
    }
    switch (status) {
      case 'active':
      case 'approved':
        return (
          label: appLang.translate('ml_status_active'),
          color: const Color(0xFF10B981),
        );
      case 'rejected':
        return (
          label: appLang.translate('ml_status_rejected'),
          color: const Color(0xFFEF4444),
        );
      default:
        return (
          label: appLang.translate('ml_status_pending'),
          color: const Color(0xFFF59E0B),
        );
    }
  }

  bool _isVip(Map<String, dynamic> job) {
    if (job['is_vip'] != true) return false;
    final until = _date(job['vip_until'] ?? job['vip_expires_at']);
    return until == null || until.isAfter(DateTime.now());
  }

  int? _daysLeft(Map<String, dynamic> job) {
    final expiry = _date(job['expires_at']);
    if (expiry == null) return null;
    final days = expiry.difference(DateTime.now()).inDays;
    return days < 0 ? null : days;
  }

  Future<void> _openStore() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const StoreScreen()));
    if (mounted) _load();
  }

  Future<void> _delete(Map<String, dynamic> job) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(appLang.translate('ml_delete_title')),
        content: Text(appLang.translate('ml_delete_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(appLang.translate('iap_cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(appLang.translate('ml_delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await Supabase.instance.client
          .rpc('owner_delete_listing', params: {'p_job_id': job['id']});
      if (!mounted) return;
      setState(() => _jobs = _jobs.where((j) => j['id'] != job['id']).toList());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(appLang.translate('ml_deleted'))),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(appLang.translate('ml_delete_failed'))),
      );
    }
  }

  Future<void> _addNew() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const AddJobScreen()));
    if (mounted) _load();
  }

  Widget _chip(String text, Color color, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(Map<String, dynamic> job) {
    final scheme = Theme.of(context).colorScheme;
    final status = _status(job);
    final days = _daysLeft(job);
    final vip = _isVip(job);
    final title = (job['title'] ?? '').toString().trim();
    final business = (job['business_name'] ?? '').toString().trim();
    final active = status.color == const Color(0xFF10B981);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          business.isEmpty ? title : business,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        if (business.isNotEmpty && title.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: scheme.onSurfaceVariant, fontSize: 13),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _chip(status.label, status.color),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (vip)
                    _chip('VIP', const Color(0xFFF59E0B),
                        icon: Icons.workspace_premium_rounded),
                  if (active && days != null)
                    _chip(
                      appLang.translateWithArgs(
                          'ml_days_left', {'days': '$days'}),
                      scheme.primary,
                      icon: Icons.schedule_rounded,
                    ),
                  if ((job['district'] ?? '').toString().isNotEmpty)
                    _chip(
                      job['district'].toString(),
                      scheme.onSurfaceVariant,
                      icon: Icons.place_outlined,
                    ),
                ],
              ),
              if (active && !vip) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _openStore,
                    icon: const Icon(Icons.workspace_premium_rounded, size: 18),
                    label: Text(appLang.translate('ml_make_vip')),
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _delete(job),
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 18, color: scheme.error),
                  label: Text(
                    appLang.translate('ml_delete'),
                    style: TextStyle(color: scheme.error),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty({required IconData icon, required String text}) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(32),
      children: [
        const SizedBox(height: 40),
        Center(
          child: Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 40, color: scheme.onPrimaryContainer),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_failed) {
      body = _empty(
        icon: Icons.wifi_off_rounded,
        text: appLang.translate('store_failed'),
      );
    } else if (_jobs.isEmpty) {
      body = _empty(
        icon: Icons.add_business_rounded,
        text: appLang.translate('ml_empty'),
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (var i = 0; i < _jobs.length; i++)
            FadeSlideIn(index: i, child: _card(_jobs[i])),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(appLang.translate('ml_title'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addNew,
        icon: const Icon(Icons.add_rounded),
        label: Text(appLang.translate('ml_add_new')),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: RefreshIndicator(onRefresh: _load, child: body),
        ),
      ),
    );
  }
}
