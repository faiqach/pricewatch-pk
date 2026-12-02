import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../services/forecast_service.dart';
import '../utils/colors.dart';

/// Real price history (solid green) plus an optional 7-day forecast (dashed
/// orange) that starts where the real line ends. Used by the crop detail and
/// analytics screens so both draw prices and forecasts the same way.
class PriceForecastChart extends StatelessWidget {
  /// Real prices to plot, oldest first: `[{'date': 'YYYY-MM-DD', 'price': num}]`.
  final List<Map<String, dynamic>> history;

  /// Forecast to append, or null for none (sample data / not enough data).
  final ForecastResult? forecast;

  /// Use day/month axis labels (for long ranges) instead of weekdays.
  final bool dateLabels;

  final bool isUrdu;
  final double height;

  const PriceForecastChart({
    super.key,
    required this.history,
    this.forecast,
    this.dateLabels = false,
    this.isUrdu = false,
    this.height = 220,
  });

  static const List<String> _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    if (history.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text(
            isUrdu ? 'کوئی ڈیٹا نہیں' : 'No price data yet',
            style: const TextStyle(color: kTextLight),
          ),
        ),
      );
    }

    final ForecastResult? forecast = this.forecast;
    final List<double> values = history.map((e) => (e['price'] as num).toDouble()).toList();

    // Chart x positions: real days first, then the forecast days.
    final int lastRealIndex = history.length - 1;
    final List<DateTime> chartDates = [
      for (final e in history) DateTime.parse(e['date'] as String),
      if (forecast != null) ...forecast.points.map((p) => p.date),
    ];

    // Y range covers the forecast too, so the dashed line isn't cut off.
    final List<double> rangeValues = [
      ...values,
      if (forecast != null) ...forecast.points.map((p) => p.price),
    ];
    double chartHigh = rangeValues.reduce(math.max);
    double chartLow = rangeValues.reduce(math.min);

    // Never zoom in tighter than ~8% of the price: otherwise a 1–2% dip
    // fills the whole chart and looks like a crash.
    final double minSpan = chartHigh * 0.08;
    if (chartHigh - chartLow < minSpan) {
      final double mid = (chartHigh + chartLow) / 2;
      chartHigh = mid + minSpan / 2;
      chartLow = mid - minSpan / 2;
    }

    final double yInterval = _niceInterval(chartHigh - chartLow, chartHigh);
    double minY = (chartLow / yInterval).floor() * yInterval;
    double maxY = (chartHigh / yInterval).ceil() * yInterval;
    // Ensure at least two intervals are visible.
    if (maxY - minY < yInterval * 2) {
      minY -= yInterval;
      maxY += yInterval;
    }
    if (minY < 0) minY = 0;

    return SizedBox(
      height: height,
      child: LineChart(
        LineChartData(
          minY: minY,
          maxY: maxY,
          gridData: FlGridData(
            show: true,
            drawVerticalLine: true,
            horizontalInterval: yInterval,
            verticalInterval: 1,
            getDrawingHorizontalLine: (value) => FlLine(
              color: kTextLight.withValues(alpha: 0.2),
              strokeWidth: 1,
              dashArray: [4, 4],
            ),
            getDrawingVerticalLine: (value) => FlLine(
              color: kTextLight.withValues(alpha: 0.15),
              strokeWidth: 1,
              dashArray: [3, 5],
            ),
          ),
          borderData: FlBorderData(
            show: true,
            border: Border.all(color: kTextLight.withValues(alpha: 0.16)),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 50,
                interval: yInterval,
                getTitlesWidget: (value, meta) => Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    value.toStringAsFixed(0),
                    style: const TextStyle(color: kTextLight, fontSize: 11),
                  ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                interval: 1,
                reservedSize: 28,
                getTitlesWidget: (value, meta) {
                  final int index = value.toInt();
                  if (value != index || index < 0 || index >= chartDates.length) {
                    return const SizedBox.shrink();
                  }
                  // Only show every nth label to avoid crowding
                  // (the forecast adds 7 more days to the axis).
                  final int step = chartDates.length > 20 ? 5 : (chartDates.length > 8 ? 2 : 1);
                  if (index % step != 0 && index != lastRealIndex) {
                    return const SizedBox.shrink();
                  }
                  final DateTime date = chartDates[index];
                  final String label = dateLabels || step > 1
                      ? '${date.day}/${date.month}'
                      : _weekdays[date.weekday - 1];
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      label,
                      style: TextStyle(
                        color: index > lastRealIndex ? kForecastColor : kTextLight,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => kPrimaryColor,
              getTooltipItems: (spots) {
                return spots.map((spot) {
                  final bool onForecastLine = spot.barIndex == 1;
                  // Both lines share the last real point; label it once.
                  if (onForecastLine && spot.x <= lastRealIndex) return null;
                  return LineTooltipItem(
                    onForecastLine
                        ? '${isUrdu ? 'پیشگوئی' : 'Forecast'}: PKR ${spot.y.toStringAsFixed(0)}'
                        : 'PKR ${spot.y.toStringAsFixed(0)}',
                    const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                  );
                }).toList();
              },
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (var i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i]),
              ],
              isCurved: true,
              // Don't let the smoothing dip below/above real prices.
              preventCurveOverShooting: true,
              color: kSecondaryColor,
              barWidth: 3.2,
              dotData: FlDotData(
                show: history.length <= 14,
                getDotPainter: (offset, bar, barIndex, index) => FlDotCirclePainter(
                  radius: 3.2,
                  color: kSecondaryColor,
                  strokeWidth: 1.2,
                  strokeColor: Colors.white,
                ),
              ),
              belowBarData: BarAreaData(
                show: true,
                color: kSecondaryColor.withValues(alpha: 0.12),
              ),
            ),
            if (forecast != null)
              LineChartBarData(
                // Starts at the last real point so the lines join.
                spots: [
                  FlSpot(lastRealIndex.toDouble(), forecast.lastPrice),
                  for (var d = 0; d < forecast.points.length; d++)
                    FlSpot((lastRealIndex + d + 1).toDouble(), forecast.points[d].price),
                ],
                isCurved: false,
                color: kForecastColor,
                barWidth: 2.4,
                dashArray: const [6, 4],
                dotData: FlDotData(
                  show: true,
                  checkToShowDot: (spot, _) => spot.x > lastRealIndex,
                  getDotPainter: (offset, bar, barIndex, index) => FlDotCirclePainter(
                    radius: 2.4,
                    color: Colors.white,
                    strokeWidth: 1.6,
                    strokeColor: kForecastColor,
                  ),
                ),
                belowBarData: BarAreaData(show: false),
              ),
          ],
        ),
      ),
    );
  }

  /// Clean, well-spaced Y-axis step so labels don't overlap.
  static double _niceInterval(double span, double high) {
    if (span == 0) return math.max(5, (high * 0.1).ceilToDouble());
    final double base = span / 5;
    if (base < 5) return 5;
    if (base < 10) return 10;
    if (base < 25) return 25;
    if (base < 50) return 50;
    if (base < 100) return 100;
    if (base < 250) return 250;
    if (base < 500) return 500;
    return (base / 100).ceil() * 100.0;
  }
}

/// "— Actual   - - Forecast (7 days)" under a price chart, or a note when
/// there isn't enough real data to forecast yet.
class PriceChartLegend extends StatelessWidget {
  final bool hasForecast;
  final bool showNotEnoughData;
  final bool isUrdu;

  const PriceChartLegend({
    super.key,
    required this.hasForecast,
    required this.showNotEnoughData,
    this.isUrdu = false,
  });

  Widget _item(Widget swatch, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          swatch,
          const SizedBox(width: 5),
          Text(text, style: const TextStyle(color: kTextLight, fontSize: 11, fontWeight: FontWeight.w600)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    if (showNotEnoughData) {
      return Row(
        children: [
          const Icon(Icons.info_outline_rounded, size: 13, color: kTextLight),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              isUrdu
                  ? 'پیشگوئی کے لیے ابھی کافی ڈیٹا نہیں (کم از کم 5 دن درکار)'
                  : 'Not enough data to forecast yet (needs at least 5 days)',
              style: const TextStyle(color: kTextLight, fontSize: 11),
            ),
          ),
        ],
      );
    }
    if (!hasForecast) return const SizedBox.shrink();

    return Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        _item(Container(width: 18, height: 3, color: kSecondaryColor), isUrdu ? 'اصل قیمت' : 'Actual'),
        _item(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++) ...[
                Container(width: 4, height: 2.5, color: kForecastColor),
                if (i < 2) const SizedBox(width: 3),
              ],
            ],
          ),
          isUrdu ? 'پیشگوئی (7 دن)' : 'Forecast (7 days)',
        ),
      ],
    );
  }
}
