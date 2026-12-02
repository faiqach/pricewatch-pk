// Price forecasting for PriceWatch PK.
//
// Pure Dart (no Flutter imports) so it is easy to unit-test.
//
// Method ("damped trend"):
//  1. Weighted least-squares line through the last ~14 days of real prices,
//     using real calendar distances between days (AMIS skips some days, so
//     list positions would distort the slope). Recent days weigh more
//     (weight halves every [halfLifeDays]), so a trend that has already
//     levelled off is not projected as if it were still going.
//  2. The slope is projected forward from the last real price (so the
//     forecast line starts exactly where the real line ends), with each
//     further day's step shrunk by [damping]. Price trends usually slow down,
//     and an undamped line quickly predicts unrealistic moves.
//
// Nothing here invents data: with too few real points it returns null and
// the UI shows "not enough data" instead of a forecast.

import 'dart:math' as math;

/// One forecast day.
class ForecastPoint {
  final DateTime date;
  final double price;

  const ForecastPoint(this.date, this.price);

  @override
  String toString() => 'ForecastPoint(${date.toIso8601String().substring(0, 10)}, '
      '${price.toStringAsFixed(2)})';
}

enum ForecastTrend { rising, stable, falling }

/// How closely recent prices follow a straight line.
enum ForecastConfidence { high, medium, low }

class ForecastResult {
  /// The next [horizonDays] days, starting the day after [lastDate].
  final List<ForecastPoint> points;

  /// Last real price and its date (where the forecast line starts).
  final double lastPrice;
  final DateTime lastDate;

  /// Recent trend of the fitted line, in price units per day (before damping).
  final double slopePerDay;

  /// Forecast change over the whole horizon vs [lastPrice], in percent.
  final double changePercent;

  final ForecastTrend trend;

  /// Share of price movement explained by the straight line (0..1).
  final double rSquared;

  /// Typical distance of real prices from the trend line, as % of the mean price.
  final double scatterPercent;

  final ForecastConfidence confidence;

  /// Number of real price points the fit used.
  final int pointsUsed;

  const ForecastResult({
    required this.points,
    required this.lastPrice,
    required this.lastDate,
    required this.slopePerDay,
    required this.changePercent,
    required this.trend,
    required this.rSquared,
    required this.scatterPercent,
    required this.confidence,
    required this.pointsUsed,
  });

  /// Forecast price at the end of the horizon.
  double get finalPrice => points.isEmpty ? lastPrice : points.last.price;
}

class ForecastService {
  ForecastService._();

  /// Total forecast change beyond which the trend is Rising / Falling.
  static const double trendThresholdPercent = 2.0;

  /// Defaults chosen by back-testing on Nov 2026 AMIS data: vegetables are
  /// volatile, so recent days dominate and trends fade quickly.
  static const double defaultHalfLifeDays = 3;
  static const double defaultDamping = 0.75;

  /// Scatter (% of mean price) limits for High / Medium confidence.
  static const double highConfidenceScatter = 3.0;
  static const double mediumConfidenceScatter = 8.0;

  /// Forecasts the next [horizonDays] days from [history].
  ///
  /// [history] items look like `{'date': 'YYYY-MM-DD', 'price': num}` (the
  /// shape of `crops/{crop}/history` docs); order doesn't matter. Entries
  /// with a missing/invalid date or a non-positive price are ignored.
  ///
  /// Uses real points from the last [lookbackDays] calendar days. If that
  /// window holds fewer than [minPoints], the most recent [minPoints] real
  /// points are used instead. Returns null when fewer than [minPoints] real
  /// points exist at all.
  ///
  /// [halfLifeDays]: a point this many days older than the newest one counts
  /// half as much in the fit (use `double.infinity` for an unweighted fit).
  /// [damping]: share of the previous day's step kept for the next day
  /// (1.0 = straight line, no damping).
  static ForecastResult? linear(
    List<Map<String, dynamic>> history, {
    int horizonDays = 7,
    int lookbackDays = 14,
    int minPoints = 5,
    double halfLifeDays = defaultHalfLifeDays,
    double damping = defaultDamping,
  }) {
    final List<_Point> all = _clean(history);
    if (all.length < minPoints || horizonDays < 1) return null;

    final DateTime lastDate = all.last.date;
    final DateTime windowStart = lastDate.subtract(Duration(days: lookbackDays - 1));
    List<_Point> used = all.where((p) => !p.date.isBefore(windowStart)).toList();
    if (used.length < minPoints) {
      used = all.sublist(all.length - minPoints);
    }

    final DateTime origin = used.first.date;
    final List<double> xs = used.map((p) => _daysBetween(origin, p.date).toDouble()).toList();
    final List<double> ys = used.map((p) => p.price).toList();
    final int n = used.length;

    // Weight halves every halfLifeDays going back from the newest point.
    final double newestX = xs.last;
    final List<double> ws = [
      for (final x in xs)
        halfLifeDays.isInfinite ? 1.0 : math.pow(0.5, (newestX - x) / halfLifeDays).toDouble(),
    ];

    double sw = 0, swx = 0, swy = 0, swxy = 0, swxx = 0;
    for (var i = 0; i < n; i++) {
      sw += ws[i];
      swx += ws[i] * xs[i];
      swy += ws[i] * ys[i];
      swxy += ws[i] * xs[i] * ys[i];
      swxx += ws[i] * xs[i] * xs[i];
    }
    final double denominator = sw * swxx - swx * swx;
    if (denominator.abs() < 1e-12) return null; // all points on the same day

    final double slope = (sw * swxy - swx * swy) / denominator;
    final double intercept = (swy - slope * swx) / sw;

    // Goodness of fit (weighted, matching the fit).
    final double meanY = swy / sw;
    double ssRes = 0, ssTot = 0;
    for (var i = 0; i < n; i++) {
      final double fitted = slope * xs[i] + intercept;
      ssRes += ws[i] * math.pow(ys[i] - fitted, 2);
      ssTot += ws[i] * math.pow(ys[i] - meanY, 2);
    }
    final double rSquared = ssTot < 1e-12 ? 1.0 : (1 - ssRes / ssTot).clamp(0.0, 1.0);
    final double scatterPercent = meanY == 0 ? 0 : math.sqrt(ssRes / sw) / meanY * 100;

    // Project forward from the last real price; each day's step is damped.
    final double lastPrice = used.last.price;
    final List<ForecastPoint> points = [];
    double price = lastPrice, step = slope;
    for (var d = 1; d <= horizonDays; d++) {
      step *= damping;
      price += step;
      points.add(ForecastPoint(lastDate.add(Duration(days: d)), math.max(0, price)));
    }

    final double changePercent =
        lastPrice == 0 ? 0 : (points.last.price - lastPrice) / lastPrice * 100;

    return ForecastResult(
      points: points,
      lastPrice: lastPrice,
      lastDate: lastDate,
      slopePerDay: slope,
      changePercent: changePercent,
      trend: trendFor(changePercent),
      rSquared: rSquared,
      scatterPercent: scatterPercent,
      confidence: _confidenceFor(scatterPercent, n),
      pointsUsed: n,
    );
  }

  /// Turns raw `crops/{crop}/history` docs into one comparable price series
  /// (`[{'date': .., 'price': ..}]`, oldest first) for charting/forecasting.
  ///
  /// * With [city]: that city's own price on the days it reported.
  /// * Without: the average across our tracked cities. Days where none of
  ///   them reported (empty `cityPrices`) carry a Punjab-wide fallback
  ///   average from different markets, which isn't comparable. If our cities
  ///   reported on most of the last [recentDays] days, every fallback day is
  ///   left out (old ones too, e.g. Potato before its season); otherwise the
  ///   crop is effectively Punjab-wide and all days are kept.
  static List<Map<String, dynamic>> priceSeries(
    List<Map<String, dynamic>> historyDocs, {
    String? city,
    int recentDays = 14,
  }) {
    final docs = [...historyDocs]
      ..sort((a, b) => '${a['date']}'.compareTo('${b['date']}'));

    if (city != null) {
      return [
        for (final d in docs)
          if (_cityPrice(d, city) case final num price) {'date': d['date'], 'price': price},
      ];
    }

    bool hasCities(Map<String, dynamic> d) =>
        d['cityPrices'] is Map && (d['cityPrices'] as Map).isNotEmpty;
    final recent = docs.length <= recentDays ? docs : docs.sublist(docs.length - recentDays);
    final int recentWithCities = recent.where(hasCities).length;
    final bool dropFallbackDays = recentWithCities * 2 > recent.length;

    return [
      for (final d in docs)
        if (d['price'] is num && (!dropFallbackDays || hasCities(d)))
          {'date': d['date'], 'price': d['price']},
    ];
  }

  static num? _cityPrice(Map<String, dynamic> doc, String city) {
    final cities = doc['cityPrices'];
    if (cities is! Map) return null;
    final entry = cities[city];
    final price = entry is Map ? entry['price'] : entry;
    return price is num ? price : null;
  }

  static ForecastTrend trendFor(double changePercent) {
    if (changePercent > trendThresholdPercent) return ForecastTrend.rising;
    if (changePercent < -trendThresholdPercent) return ForecastTrend.falling;
    return ForecastTrend.stable;
  }

  static ForecastConfidence _confidenceFor(double scatterPercent, int pointsUsed) {
    ForecastConfidence level;
    if (scatterPercent <= highConfidenceScatter) {
      level = ForecastConfidence.high;
    } else if (scatterPercent <= mediumConfidenceScatter) {
      level = ForecastConfidence.medium;
    } else {
      level = ForecastConfidence.low;
    }
    // Very few points: never claim high confidence.
    if (pointsUsed < 8 && level == ForecastConfidence.high) {
      level = ForecastConfidence.medium;
    }
    return level;
  }

  static List<_Point> _clean(List<Map<String, dynamic>> history) {
    final Map<DateTime, double> byDay = {};
    for (final entry in history) {
      final dynamic rawDate = entry['date'];
      final dynamic rawPrice = entry['price'];
      if (rawDate is! String || rawPrice is! num) continue;
      final DateTime? parsed = DateTime.tryParse(rawDate);
      if (parsed == null || rawPrice <= 0 || rawPrice.isNaN) continue;
      // Date only, in UTC, so day differences ignore time zones and DST.
      byDay[DateTime.utc(parsed.year, parsed.month, parsed.day)] = rawPrice.toDouble();
    }
    final points = byDay.entries.map((e) => _Point(e.key, e.value)).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    return points;
  }

  static int _daysBetween(DateTime a, DateTime b) => b.difference(a).inDays;
}

class _Point {
  final DateTime date;
  final double price;
  const _Point(this.date, this.price);
}
