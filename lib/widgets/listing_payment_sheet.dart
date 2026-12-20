import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../services/app_language.dart';

/// Bottom sheet shown when a new listing needs a paid listing right.
/// Returns true when the user chooses to buy.
Future<bool> showListingPaymentSheet(
  BuildContext context, {
  String? price,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (ctx) => _ListingPaymentSheet(price: price),
  );
  return result == true;
}

class _ListingPaymentSheet extends StatelessWidget {
  const _ListingPaymentSheet({this.price});

  final String? price;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final buyLabel = price == null || price!.isEmpty
        ? appLang.translate('iap_buy')
        : '${appLang.translate('iap_buy')} · $price';

    Widget perk(IconData icon, String key) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(appLang.translate(key), style: text.bodyMedium),
              ),
            ],
          ),
        );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  CupertinoIcons.star_fill,
                  size: 34,
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              appLang.translate('iap_sheet_title'),
              textAlign: TextAlign.center,
              style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              appLang.translate('iap_credit_body'),
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            perk(CupertinoIcons.eye_fill, 'iap_sheet_perk_1'),
            perk(Icons.verified_rounded, 'iap_sheet_perk_2'),
            perk(CupertinoIcons.lock_fill, 'iap_sheet_perk_3'),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(
                buyLabel,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(appLang.translate('iap_cancel')),
            ),
          ],
        ),
      ),
    );
  }
}
