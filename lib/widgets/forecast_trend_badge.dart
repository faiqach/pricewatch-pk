import 'package:flutter/material.dart';

import '../services/forecast_service.dart';
import '../utils/colors.dart';

/// Pill showing the 7-day forecast direction, e.g. "▲ Rising +3.2% · High confidence".
class ForecastTrendBadge extends StatelessWidget {
  final ForecastResult forecast;
  final bool isUrdu;

  const ForecastTrendBadge({super.key, required this.forecast, this.isUrdu = false});

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color, String label) = switch (forecast.trend) {
      ForecastTrend.rising => (
          Icons.trending_up_rounded,
          Colors.green.shade700,
          isUrdu ? 'بڑھ رہی ہے' : 'Rising',
        ),
      ForecastTrend.falling => (
          Icons.trending_down_rounded,
          Colors.red.shade700,
          isUrdu ? 'کم ہو رہی ہے' : 'Falling',
        ),
      ForecastTrend.stable => (
          Icons.trending_flat_rounded,
          Colors.amber.shade800,
          isUrdu ? 'مستحکم' : 'Stable',
        ),
    };

    final double pct = forecast.changePercent;
    final String change =
        forecast.trend == ForecastTrend.stable ? '' : ' ${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}%';

    final String confidence = switch (forecast.confidence) {
      ForecastConfidence.high => isUrdu ? 'زیادہ اعتماد' : 'High confidence',
      ForecastConfidence.medium => isUrdu ? 'درمیانہ اعتماد' : 'Medium confidence',
      ForecastConfidence.low => isUrdu ? 'کم اعتماد' : 'Low confidence',
    };

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 2,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
              Text(
                '${isUrdu ? '7 دن' : '7-day'}: $label$change',
                style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
        Text(
          confidence,
          style: const TextStyle(color: kTextLight, fontSize: 10, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
