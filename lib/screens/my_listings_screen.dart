import 'package:flutter/cupertino.dart';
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

enum _Filter { all, active, pending, closed }

enum _Kind { active, pending, closed }

class _MyListingsScreenState extends State<MyListingsScreen> {
  static const _green = Color(0xFF34C759);
  static const _orange = Color(0xFFFF9500);
  static const _red = Color(0xFFFF3B30);
  static const _gray = Color(0xFF8E8E93);

  List<Map<String, dynamic>> _jobs = const [];
  bool _loading = true;
  bool _failed = false;
  _Filter _filter = _Filter.all;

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

  bool _isExpired(Map<String, dynamic> job) {
    final status = (job['ad_status'] ?? '').toString().toLowerCase();
    final expiry = _date(job['expires_at']);
    return status == 'expired' ||
        (expiry != null && expiry.isBefore(DateTime.now()));
  }

  _Kind _kind(Map<String, dynamic> job) {
    final status = (job['ad_status'] ?? '').toString().toLowerCase();
    if (_isExpired(job) || status == 'rejected') return _Kind.closed;
    if (status == 'active' || status == 'approved') return _Kind.active;
    return _Kind.pending;
  }

  ({String label, Color color}) _status(Map<String, dynamic> job) {
    final status = (job['ad_status'] ?? '').toString().toLowerCase();
    if (_isExpired(job)) {
      return (label: appLang.translate('ml_status_expired'), color: _gray);
    }
    switch (status) {
      case 'active':
      case 'approved':
        return (label: appLang.translate('ml_status_active'), color: _green);
      case 'rejected':
        return (label: appLang.translate('ml_status_rejected'), color: _red);
      default:
        return (label: appLang.translate('ml_status_pending'), color: _orange);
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
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(appLang.translate('ml_delete_title')),
        content: Text(appLang.translate('ml_delete_body')),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(appLang.translate('iap_cancel')),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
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

  void _showActions(Map<String, dynamic> job) {
    final canVip = _kind(job) == _Kind.active && !_isVip(job);
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        actions: [
          if (canVip)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(ctx).pop();
                _openStore();
              },
              child: Text(appLang.translate('ml_make_vip')),
            ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(ctx).pop();
              _delete(job);
            },
            child: Text(appLang.translate('ml_delete')),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(appLang.translate('iap_cancel')),
        ),
      ),
    );
  }

  Widget _chip(String text, Color color, {IconData? icon, bool dot = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ] else if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(Map<String, dynamic> job) {
    final scheme = Theme.of(context).colorScheme;
    final status = _status(job);
    final kind = _kind(job);
    final days = _daysLeft(job);
    final vip = _isVip(job);
    final title = (job['title'] ?? '').toString().trim();
    final business = (job['business_name'] ?? '').toString().trim();
    final heading = business.isEmpty ? title : business;
    final sub = business.isNotEmpty && title.isNotEmpty ? title : '';
    final district = (job['district'] ?? '').toString();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        padding: const EdgeInsets.fromLTRB(14, 14, 6, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: status.color.withOpacity(0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(CupertinoIcons.briefcase_fill,
                      size: 22, color: status.color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          heading,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                          ),
                        ),
                        if (sub.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _showActions(job),
                  icon: Icon(CupertinoIcons.ellipsis_circle,
                      color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _chip(status.label, status.color, dot: true),
                  if (vip)
                    _chip('VIP', _orange, icon: CupertinoIcons.star_fill),
                  if (kind == _Kind.active && days != null)
                    _chip(
                      appLang.translateWithArgs(
                          'ml_days_left', {'days': '$days'}),
                      scheme.primary,
                      icon: CupertinoIcons.clock,
                    ),
                  if (district.isNotEmpty)
                    _chip(
                      district,
                      scheme.onSurfaceVariant,
                      icon: CupertinoIcons.map_pin_ellipse,
                    ),
                ],
              ),
            ),
            if (kind == _Kind.active && !vip) ...[
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Material(
                  color: _orange.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _openStore,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(CupertinoIcons.star_fill,
                              size: 16, color: _orange),
                          const SizedBox(width: 8),
                          Text(
                            appLang.translate('ml_make_vip'),
                            style: const TextStyle(
                              color: _orange,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _empty({required IconData icon, required String text}) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(32),
      children: [
        const SizedBox(height: 40),
        Center(
          child: Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: scheme.primary.withOpacity(0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 38, color: scheme.primary),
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

  String _filterLabel(_Filter f, int count) {
    final key = switch (f) {
      _Filter.all => 'ml_filter_all',
      _Filter.active => 'ml_filter_active',
      _Filter.pending => 'ml_filter_pending',
      _Filter.closed => 'ml_filter_closed',
    };
    return '${appLang.translate(key)} $count';
  }

  Widget _filterBar() {
    final scheme = Theme.of(context).colorScheme;
    int count(_Filter f) => switch (f) {
          _Filter.all => _jobs.length,
          _Filter.active =>
            _jobs.where((j) => _kind(j) == _Kind.active).length,
          _Filter.pending =>
            _jobs.where((j) => _kind(j) == _Kind.pending).length,
          _Filter.closed =>
            _jobs.where((j) => _kind(j) == _Kind.closed).length,
        };
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SizedBox(
        width: double.infinity,
        child: CupertinoSlidingSegmentedControl<_Filter>(
          groupValue: _filter,
          backgroundColor: scheme.surfaceContainerHigh,
          thumbColor: scheme.surface,
          onValueChanged: (v) {
            if (v != null) setState(() => _filter = v);
          },
          children: {
            for (final f in _Filter.values)
              f: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  _filterLabel(f, count(f)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget body;
    if (_loading) {
      body = const Center(child: CupertinoActivityIndicator(radius: 14));
    } else if (_failed) {
      body = _empty(
        icon: CupertinoIcons.exclamationmark_triangle,
        text: appLang.translate('store_failed'),
      );
    } else if (_jobs.isEmpty) {
      body = _empty(
        icon: CupertinoIcons.plus_circle_fill,
        text: appLang.translate('ml_empty'),
      );
    } else {
      final shown = _jobs.where((j) {
        switch (_filter) {
          case _Filter.all:
            return true;
          case _Filter.active:
            return _kind(j) == _Kind.active;
          case _Filter.pending:
            return _kind(j) == _Kind.pending;
          case _Filter.closed:
            return _kind(j) == _Kind.closed;
        }
      }).toList();
      body = ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _filterBar(),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Text(
                appLang.translate('ml_filter_empty'),
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15),
              ),
            )
          else
            for (var i = 0; i < shown.length; i++)
              FadeSlideIn(index: i, child: _card(shown[i])),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(appLang.translate('ml_title'))),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Align(
          heightFactor: 1,
          alignment: Alignment.center,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _addNew,
                icon: const Icon(CupertinoIcons.plus, size: 20),
                label: Text(appLang.translate('ml_add_new')),
              ),
            ),
          ),
        ),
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
