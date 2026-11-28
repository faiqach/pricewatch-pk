import 'package:flutter/material.dart';

import '../utils/colors.dart';
import '../utils/constants.dart';

/// Small label telling the user how trustworthy a price is:
///   * "Sample data"            – built-in placeholder, not a real price
///   * "Outdated · 5 days old"  – real price, but older than [kOutdatedAfterDays]
///   * "Updated today" / "Updated 2 days ago" – fresh real price
class PriceFreshnessLabel extends StatelessWidget {
  final DateTime? priceDate;
  final bool isSample;
  final bool isUrdu;

  /// Use white text, for coloured/gradient backgrounds.
  final bool onDark;

  /// Where the price comes from, e.g. "Lahore" or "Avg". Shown before the date.
  final String? scope;

  const PriceFreshnessLabel({
    super.key,
    required this.priceDate,
    required this.isSample,
    this.isUrdu = false,
    this.onDark = false,
    this.scope,
  });

  static int? _daysAgo(DateTime? date) {
    if (date == null) return null;
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day).difference(date).inDays;
  }

  @override
  Widget build(BuildContext context) {
    final int? days = _daysAgo(priceDate);
    final String prefix = (scope == null || scope!.isEmpty) ? '' : '$scope · ';

    if (isSample || days == null) {
      return _chip(
        icon: Icons.info_outline_rounded,
        text: isUrdu ? 'نمونہ ڈیٹا' : 'Sample data',
        color: onDark ? Colors.white : Colors.blueGrey.shade600,
        background: onDark ? Colors.white24 : Colors.blueGrey.shade50,
      );
    }

    if (days > kOutdatedAfterDays) {
      return _chip(
        icon: Icons.schedule_rounded,
        text: prefix + (isUrdu ? 'پرانی قیمت · $days دن' : 'Outdated · $days days old'),
        color: onDark ? Colors.white : Colors.orange.shade800,
        background: onDark ? Colors.orange.withValues(alpha: 0.35) : Colors.orange.shade50,
      );
    }

    final String text;
    if (days <= 0) {
      text = isUrdu ? 'آج اپڈیٹ ہوا' : 'Updated today';
    } else if (days == 1) {
      text = isUrdu ? 'کل اپڈیٹ ہوا' : 'Updated yesterday';
    } else {
      text = isUrdu ? '$days دن پہلے اپڈیٹ ہوا' : 'Updated $days days ago';
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          scope != null && scope!.isNotEmpty ? Icons.location_on_rounded : Icons.verified_rounded,
          size: 11,
          color: onDark ? Colors.white70 : kSecondaryColor,
        ),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            prefix + text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: onDark ? Colors.white70 : kTextLight,
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Widget _chip({
    required IconData icon,
    required String text,
    required Color color,
    required Color background,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 10, color: color),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 9, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
