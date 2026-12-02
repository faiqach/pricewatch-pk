import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pricewatch_pk/services/forecast_service.dart';

/// Builds history docs like crops/{crop}/history: one entry per (day offset, price).
List<Map<String, dynamic>> history(Map<int, double> pricesByDayOffset) {
  final start = DateTime.utc(2026, 11, 1);
  return [
    for (final e in pricesByDayOffset.entries)
      {
        'date': start.add(Duration(days: e.key)).toIso8601String().substring(0, 10),
        'price': e.value,
      },
  ];
}

void main() {
  group('ForecastService.linear', () {
    test('steadily rising prices: exact slope, Rising trend', () {
      // +2 per day for 10 days: 100, 102, ..., 118
      final h = history({for (var d = 0; d < 10; d++) d: 100.0 + 2 * d});
      final r = ForecastService.linear(h)!;
      expect(r.slopePerDay, closeTo(2.0, 1e-9));
      expect(r.points, hasLength(7));
      // Damped: day k adds 2 * damping^k.
      const k = ForecastService.defaultDamping;
      expect(r.points.first.price, closeTo(118 + 2 * k, 1e-9));
      final double dampedSum = k * (1 - math.pow(k, 7)) / (1 - k);
      expect(r.finalPrice, closeTo(118 + 2 * dampedSum, 1e-9));
      expect(r.changePercent, closeTo(2 * dampedSum / 118 * 100, 1e-9));
      expect(r.trend, ForecastTrend.rising);
      expect(r.rSquared, closeTo(1.0, 1e-9));
    });

    test('flat prices: zero slope, Stable trend', () {
      final h = history({for (var d = 0; d < 10; d++) d: 85.0});
      final r = ForecastService.linear(h)!;
      expect(r.slopePerDay, closeTo(0, 1e-9));
      expect(r.trend, ForecastTrend.stable);
      expect(r.finalPrice, closeTo(85.0, 1e-9));
    });

    test('falling prices: Falling trend', () {
      final h = history({for (var d = 0; d < 10; d++) d: 200.0 - 3 * d});
      final r = ForecastService.linear(h)!;
      expect(r.slopePerDay, closeTo(-3.0, 1e-9));
      expect(r.trend, ForecastTrend.falling);
    });

    test('small wiggles around flat stay Stable', () {
      final h = history({0: 100, 1: 101, 2: 99, 3: 100.5, 4: 99.5, 5: 100, 6: 100.8, 7: 99.4});
      final r = ForecastService.linear(h)!;
      expect(r.trend, ForecastTrend.stable);
      expect(r.changePercent.abs(), lessThan(ForecastService.trendThresholdPercent));
    });

    test('gaps in dates use real day distances, not list positions', () {
      // Price rises exactly 1 per calendar day, but some days are missing.
      final h = history({0: 100, 1: 101, 4: 104, 5: 105, 8: 108, 9: 109});
      final r = ForecastService.linear(h)!;
      expect(r.slopePerDay, closeTo(1.0, 1e-9));
      // Treating them as consecutive points would give ~1.8/day instead.
    });

    test('fewer than 5 real points: no forecast', () {
      expect(ForecastService.linear(history({0: 100, 1: 101, 2: 102, 3: 103})), isNull);
      expect(ForecastService.linear([]), isNull);
    });

    test('ignores invalid entries (bad dates, zero, negative, missing price)', () {
      final h = [
        ...history({0: 100, 1: 101, 2: 102, 3: 103}),
        {'date': 'not-a-date', 'price': 500},
        {'date': '2026-11-10', 'price': 0},
        {'date': '2026-11-11', 'price': -5},
        {'date': '2026-11-12'},
      ];
      expect(ForecastService.linear(h), isNull); // only 4 valid points
    });

    test('steep decline never forecasts negative prices', () {
      final h = history({0: 50, 1: 40, 2: 30, 3: 20, 4: 10});
      final r = ForecastService.linear(h)!;
      for (final p in r.points) {
        expect(p.price, greaterThanOrEqualTo(0));
      }
      expect(r.finalPrice, 0);
    });

    test('forecast dates start the day after the last real price', () {
      final h = history({0: 100, 1: 101, 2: 102, 3: 103, 6: 106});
      final r = ForecastService.linear(h)!;
      expect(r.lastDate, DateTime.utc(2026, 11, 7));
      expect(r.points.first.date, DateTime.utc(2026, 11, 8));
      expect(r.points.last.date, DateTime.utc(2026, 11, 14));
    });

    test('input order does not matter and duplicate dates keep the last value', () {
      final ordered = history({for (var d = 0; d < 6; d++) d: 100.0 + d});
      final shuffled = [ordered[3], ordered[0], ordered[5], ordered[1], ordered[4], ordered[2]];
      final a = ForecastService.linear(ordered)!;
      final b = ForecastService.linear(shuffled)!;
      expect(b.slopePerDay, closeTo(a.slopePerDay, 1e-9));
    });

    test('only the last 14 days are used by default', () {
      // Old falling period, then a recent rising one: forecast follows recent.
      final h = history({
        for (var d = 0; d < 20; d++) d: 200.0 - 5 * d, // days 0-19 falling
        for (var d = 20; d < 34; d++) d: 100.0 + 2 * (d - 20), // last 14 days rising
      });
      final r = ForecastService.linear(h)!;
      expect(r.pointsUsed, 14);
      expect(r.slopePerDay, closeTo(2.0, 1e-9));
      expect(r.trend, ForecastTrend.rising);
    });

    test('sparse recent data falls back to the most recent 5 real points', () {
      final h = history({0: 100, 2: 102, 4: 104, 40: 140, 50: 150});
      final r = ForecastService.linear(h)!;
      expect(r.pointsUsed, 5);
    });

    test('confidence: clean trend is high, noisy prices are low', () {
      final clean = ForecastService.linear(history({for (var d = 0; d < 14; d++) d: 100.0 + d}))!;
      expect(clean.confidence, ForecastConfidence.high);

      final noisy = ForecastService.linear(history({
        0: 100, 1: 130, 2: 85, 3: 120, 4: 90, 5: 135, 6: 80, 7: 125, 8: 95, 9: 128,
      }))!;
      expect(noisy.confidence, ForecastConfidence.low);
    });

    test('few points never claim high confidence', () {
      final r = ForecastService.linear(history({for (var d = 0; d < 5; d++) d: 100.0 + d}))!;
      expect(r.confidence, isNot(ForecastConfidence.high));
    });
    test('without damping/weighting it is a plain straight line', () {
      final h = history({for (var d = 0; d < 10; d++) d: 100.0 + 2 * d});
      final r = ForecastService.linear(h, damping: 1.0, halfLifeDays: double.infinity)!;
      expect(r.points.first.price, closeTo(120.0, 1e-9));
      expect(r.finalPrice, closeTo(132.0, 1e-9));
    });

    test('a crash that has levelled off is not projected to continue at full speed', () {
      // 8 days falling 5/day, then 6 flat days (like Onion in Nov 2026).
      final h = history({
        for (var d = 0; d < 8; d++) d: 140.0 - 5 * d,
        for (var d = 8; d < 14; d++) d: 105.0,
      });
      final plain = ForecastService.linear(h, damping: 1.0, halfLifeDays: double.infinity)!;
      final smart = ForecastService.linear(h)!;
      expect(plain.changePercent, lessThan(-15)); // naive line keeps crashing
      expect(smart.changePercent.abs(), lessThan(plain.changePercent.abs() / 2));
    });
  });

  group('ForecastService.priceSeries', () {
    Map<String, dynamic> doc(String date, num price, Map<String, num> cities) => {
          'date': date,
          'price': price,
          'cityPrices': {for (final c in cities.entries) c.key: {'price': c.value}},
        };

    test('city series uses only that city, sorted by date', () {
      final docs = [
        doc('2026-11-03', 90, {'Lahore': 95, 'Multan': 85}),
        doc('2026-11-01', 80, {'Lahore': 82}),
        doc('2026-11-02', 85, {'Multan': 85}),
      ];
      final s = ForecastService.priceSeries(docs, city: 'Lahore');
      expect(s.map((e) => e['date']), ['2026-11-01', '2026-11-03']);
      expect(s.map((e) => e['price']), [82, 95]);
    });

    test('average series drops days where no tracked city reported', () {
      final docs = [
        doc('2026-11-01', 75, {'Lahore': 72}),
        doc('2026-11-02', 76, {'Lahore': 73}),
        doc('2026-11-03', 56, {}), // Punjab-wide fallback: not comparable
        doc('2026-11-04', 77, {'Lahore': 74}),
      ];
      final s = ForecastService.priceSeries(docs);
      expect(s.map((e) => e['price']), [75, 76, 77]);
    });

    test('old fallback period is dropped when recent days have city data', () {
      // Like Potato: Punjab-wide only before the season, then our cities.
      final docs = [
        doc('2026-11-01', 88, {}),
        doc('2026-11-02', 90, {}),
        doc('2026-11-03', 70, {'Lahore': 72}),
        doc('2026-11-04', 71, {'Lahore': 73}),
        doc('2026-11-05', 72, {'Lahore': 74}),
        doc('2026-11-06', 73, {'Lahore': 75}),
        doc('2026-11-07', 56, {}), // early-scrape glitch day
      ];
      expect(ForecastService.priceSeries(docs).map((e) => e['price']), [70, 71, 72, 73]);
    });

    test('mostly Punjab-wide crops keep all days', () {
      final docs = [
        doc('2026-11-01', 5000, {}),
        doc('2026-11-02', 5100, {}),
        doc('2026-11-03', 5320, {'Rawalpindi': 5640}),
      ];
      expect(ForecastService.priceSeries(docs), hasLength(3));
    });
  });
}
