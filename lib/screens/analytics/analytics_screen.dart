import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../data/dummy_data.dart';
import '../../models/crop_model.dart';
import '../../services/firestore_service.dart';
import '../../services/forecast_service.dart';
import '../../utils/city_provider.dart';
import '../../utils/colors.dart';
import '../../utils/constants.dart';
import '../../utils/language_provider.dart';
import '../../widgets/forecast_trend_badge.dart';
import '../../widgets/price_forecast_chart.dart';
import '../../widgets/price_freshness_label.dart';

/// Price analytics from real scraped data: price trend + 7-day forecast for
/// one crop, today's change for every crop, and a few headline numbers.
class AnalyticsScreen extends StatefulWidget {
  static const String routeName = '/analytics';

  const AnalyticsScreen({super.key});

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  final FirestoreService _firestore = FirestoreService();
  late final Stream<List<Map<String, dynamic>>> _cropsStream = _firestore.watchCropsCombined();
  // One history stream per crop, reused across rebuilds (no flicker/re-reads).
  final Map<String, Stream<List<Map<String, dynamic>>>> _historyStreams = {};

  bool _is30Days = false;
  String? _selectedCrop;

  @override
  Widget build(BuildContext context) {
    final bool isUrdu = LanguageScope.of(context).isUrdu;
    final String city = CityScope.of(context).city;

    return Scaffold(
      appBar: AppBar(
        title: Text(isUrdu ? 'قیمتوں کا تجزیہ' : 'Price Analytics'),
        backgroundColor: kPrimaryColor,
        foregroundColor: Colors.white,
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _cropsStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator(color: kPrimaryColor));
          }

          final bool cropsAreSample = (snapshot.data ?? []).isEmpty;
          final List<CropModel> crops = (cropsAreSample ? DummyData.crops : snapshot.data!)
              .map(CropModel.fromMap)
              .toList();
          final List<String> names = crops.map((c) => c.name).toList();
          final String selected =
              names.contains(_selectedCrop) ? _selectedCrop! : (names.contains('Wheat') ? 'Wheat' : names.first);

          return ListView(
            padding: const EdgeInsets.fromLTRB(kDefaultPadding, 14, kDefaultPadding, 20),
            children: [
              _buildTrendSection(selected, names, city, isUrdu),
              const SizedBox(height: 18),
              _buildTodayChangeSection(crops, cropsAreSample, isUrdu),
              const SizedBox(height: 18),
              _buildSummaryGrid(crops, cropsAreSample, isUrdu),
            ],
          );
        },
      ),
    );
  }

  // ── Price trend + forecast for one crop ────────────────────────────────

  Widget _buildTrendSection(String crop, List<String> names, String city, bool isUrdu) {
    return _SectionCard(
      child: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _historyStreams.putIfAbsent(crop, () => _firestore.watchCropHistory(crop)),
        builder: (context, snapshot) {
          final List<Map<String, dynamic>> raw = snapshot.data ?? [];

          // Same series rules as the crop screen: the selected city's own
          // prices when it has enough, otherwise the tracked-city average.
          List<Map<String, dynamic>> series = ForecastService.priceSeries(raw, city: city);
          bool isCitySeries = true;
          if (series.length < 2) {
            series = ForecastService.priceSeries(raw);
            isCitySeries = false;
          }
          final bool isSample = series.isEmpty;
          if (isSample) {
            series = DummyData.historyForCrop(crop, fallbackPrice: 100);
          }
          final ForecastResult? forecast = isSample ? null : ForecastService.linear(series);
          final int days = _is30Days ? 30 : 7;
          final List<Map<String, dynamic>> shown =
              series.length <= days ? series : series.sublist(series.length - days);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      isUrdu ? 'قیمت کا رجحان' : 'Price Trend',
                      style: const TextStyle(color: kTextDark, fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                  ),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: crop,
                      items: names
                          .map((c) => DropdownMenuItem(
                                value: c,
                                child: Text(c, style: const TextStyle(fontWeight: FontWeight.w600)),
                              ))
                          .toList(),
                      onChanged: (c) => setState(() => _selectedCrop = c),
                      icon: const Icon(Icons.arrow_drop_down, color: kPrimaryColor),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  if (isSample)
                    PriceFreshnessLabel(priceDate: null, isSample: true, isUrdu: isUrdu)
                  else
                    Text(
                      isCitySeries ? city : (isUrdu ? 'شہروں کی اوسط' : 'City average'),
                      style: const TextStyle(color: kTextLight, fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  const Spacer(),
                  _RangeChip(label: '7D', selected: !_is30Days, onTap: () => setState(() => _is30Days = false)),
                  const SizedBox(width: 6),
                  _RangeChip(label: '30D', selected: _is30Days, onTap: () => setState(() => _is30Days = true)),
                ],
              ),
              if (forecast != null) ...[
                const SizedBox(height: 6),
                ForecastTrendBadge(forecast: forecast, isUrdu: isUrdu),
              ],
              const SizedBox(height: 12),
              PriceForecastChart(history: shown, forecast: forecast, dateLabels: _is30Days, isUrdu: isUrdu),
              const SizedBox(height: 8),
              PriceChartLegend(
                hasForecast: forecast != null,
                showNotEnoughData: !isSample && forecast == null,
                isUrdu: isUrdu,
              ),
            ],
          );
        },
      ),
    );
  }

  // ── Today's % change for every crop ────────────────────────────────────

  static double _changePercent(CropModel c) =>
      c.previousPrice == 0 ? 0 : (c.price - c.previousPrice) / c.previousPrice * 100;

  Widget _buildTodayChangeSection(List<CropModel> crops, bool isSample, bool isUrdu) {
    // Percent change, not raw prices: crops use different units (kg vs 40kg),
    // so comparing raw prices across crops would be meaningless.
    final List<CropModel> sorted = [...crops]
      ..sort((a, b) => _changePercent(b).compareTo(_changePercent(a)));
    final double maxAbs = sorted.fold<double>(1, (m, c) {
      final double v = _changePercent(c).abs();
      return v > m ? v : m;
    });
    // Round the axis to a multiple of 5 so labels are evenly spaced (e.g. -10, -5, 0, 5, 10).
    final double limit = ((maxAbs * 1.1) / 5).ceil() * 5.0;

    return _SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isUrdu ? 'آج کی تبدیلی (%)' : "Today's Change (%)",
            style: const TextStyle(color: kTextDark, fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          isSample
              ? PriceFreshnessLabel(priceDate: null, isSample: true, isUrdu: isUrdu)
              : Text(
                  isUrdu ? 'پچھلی قیمت کے مقابلے میں، شہروں کی اوسط' : 'vs previous price, city average',
                  style: const TextStyle(color: kTextLight, fontSize: 11),
                ),
          const SizedBox(height: 14),
          SizedBox(
            height: 210,
            child: BarChart(
              BarChartData(
                minY: -limit,
                maxY: limit,
                borderData: FlBorderData(show: false),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: limit / 2,
                  getDrawingHorizontalLine: (value) => FlLine(
                    color: value == 0 ? kTextLight.withValues(alpha: 0.5) : kTextLight.withValues(alpha: 0.12),
                    strokeWidth: 1,
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) => kPrimaryColor,
                    getTooltipItem: (group, groupIndex, rod, rodIndex) => BarTooltipItem(
                      '${sorted[group.x].name}\n${rod.toY >= 0 ? '+' : ''}${rod.toY.toStringAsFixed(1)}%',
                      const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12),
                    ),
                  ),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 38,
                      interval: limit / 2,
                      getTitlesWidget: (value, meta) => Text(
                        '${value.toStringAsFixed(0)}%',
                        style: const TextStyle(color: kTextLight, fontSize: 10),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 30,
                      getTitlesWidget: (value, meta) {
                        final int i = value.toInt();
                        if (i < 0 || i >= sorted.length) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(sorted[i].imageEmoji, style: const TextStyle(fontSize: 16)),
                        );
                      },
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < sorted.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: _changePercent(sorted[i]),
                          width: 16,
                          borderRadius: BorderRadius.circular(4),
                          color: _changePercent(sorted[i]) >= 0 ? Colors.green.shade600 : Colors.red.shade600,
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Headline numbers ───────────────────────────────────────────────────

  Widget _buildSummaryGrid(List<CropModel> crops, bool isSample, bool isUrdu) {
    if (crops.isEmpty) return const SizedBox.shrink();

    String pct(double v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)}%';
    final CropModel rise = crops.reduce((a, b) => _changePercent(a) >= _changePercent(b) ? a : b);
    final CropModel fall = crops.reduce((a, b) => _changePercent(a) <= _changePercent(b) ? a : b);
    final CropModel markup = crops.reduce((a, b) => a.deviationPercent >= b.deviationPercent ? a : b);
    final DateTime? latest = crops
        .map((c) => c.priceDate)
        .whereType<DateTime>()
        .fold<DateTime?>(null, (m, d) => m == null || d.isAfter(m) ? d : m);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isSample) ...[
          PriceFreshnessLabel(priceDate: null, isSample: true, isUrdu: isUrdu),
          const SizedBox(height: 8),
        ],
        GridView.count(
          physics: const NeverScrollableScrollPhysics(),
          shrinkWrap: true,
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.3,
          children: [
            _SummaryCard(
              icon: Icons.trending_up,
              iconColor: Colors.green.shade700,
              // Only name a "biggest rise" if something actually went up.
              value: _changePercent(rise) > 0
                  ? '${rise.name} ${pct(_changePercent(rise))}'
                  : (isUrdu ? 'آج کوئی اضافہ نہیں' : 'No rises today'),
              label: isUrdu ? 'آج سب سے زیادہ اضافہ' : 'Biggest Rise Today',
            ),
            _SummaryCard(
              icon: Icons.trending_down,
              iconColor: Colors.red,
              value: _changePercent(fall) < 0
                  ? '${fall.name} ${pct(_changePercent(fall))}'
                  : (isUrdu ? 'آج کوئی کمی نہیں' : 'No falls today'),
              label: isUrdu ? 'آج سب سے زیادہ کمی' : 'Biggest Fall Today',
            ),
            _SummaryCard(
              icon: Icons.storefront_outlined,
              iconColor: markup.isOverpriced ? Colors.red : kHighlightColor,
              value: '${markup.name} ${pct(markup.deviationPercent)}',
              label: isUrdu ? 'سب سے زیادہ ریٹیل مارجن' : 'Highest Retail Markup',
            ),
            _SummaryCard(
              icon: Icons.update,
              iconColor: Colors.blue,
              value: latest == null ? '—' : '${latest.day}/${latest.month}/${latest.year}',
              label: isUrdu ? 'آخری اپڈیٹ (AMIS)' : 'Last Update (AMIS)',
            ),
          ],
        ),
      ],
    );
  }
}

class _RangeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _RangeChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 11)),
      selected: selected,
      selectedColor: kSecondaryColor,
      labelStyle: TextStyle(color: selected ? Colors.white : kTextDark, fontWeight: FontWeight.w600),
      onSelected: (_) => onTap(),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final Widget child;

  const _SectionCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(kDefaultBorderRadius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String value;
  final String label;

  const _SummaryCard({
    required this.icon,
    required this.iconColor,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const Spacer(),
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: kTextDark, fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(color: kTextLight, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
