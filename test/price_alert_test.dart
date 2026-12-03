import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pricewatch_pk/models/crop_model.dart';
import 'package:pricewatch_pk/models/price_alert_model.dart';
import 'package:pricewatch_pk/services/price_alert_service.dart';

PriceAlertModel alert(String condition, double target) => PriceAlertModel(
      id: '1',
      commodityName: 'Tomato',
      targetPrice: target,
      condition: condition,
      mandiId: 'default',
      enabled: true,
      createdAt: DateTime(2026, 12, 1),
    );

void main() {
  test('above alert triggers at or over the target only', () {
    expect(alert('above', 90).isTriggeredBy(89.9), isFalse);
    expect(alert('above', 90).isTriggeredBy(90), isTrue);
    expect(alert('above', 90).isTriggeredBy(95), isTrue);
  });

  test('below alert triggers at or under the target only', () {
    expect(alert('below', 80).isTriggeredBy(80.1), isFalse);
    expect(alert('below', 80).isTriggeredBy(80), isTrue);
    expect(alert('below', 80).isTriggeredBy(70), isTrue);
  });

  test('realByName keeps only real scraped crops, priced for the city', () {
    final live = CropModel.realByName([
      {
        'name': 'Tomato',
        'price': 85.0,
        'priceDate': '2026-12-02',
        'cityPrices': {'Lahore': {'price': 90.0}},
      },
      {'name': 'Apple (Kala Kulu)', 'price': 300.0}, // dummy: no priceDate
    ], city: 'Lahore');
    expect(live.keys, ['Tomato']);
    expect(live['Tomato']!.price, 90.0);
    expect(live['Tomato']!.priceCity, 'Lahore');
  });

  group('checkAlerts', () {
    final List<String> sent = [];
    Future<void> fake({required int id, required String title, required String body}) async =>
        sent.add(body);
    final service = PriceAlertService.instance;

    setUp(() async {
      sent.clear();
      SharedPreferences.setMockInitialValues({
        'price_alerts': PriceAlertModel.listToJson([alert('above', 85)]),
      });
    });

    test('notifies once per price, again for a new day, and after re-crossing', () async {
      // Note: the service is a singleton that caches alerts; the first test sets them up.
      expect(await service.checkAlerts({'Tomato': tomatoAt(90, '2026-12-02')}, notify: fake), 1);
      expect(sent.single, contains('Tomato is now PKR 90 per kg'));

      // Same price again (app reopened): no repeat.
      expect(await service.checkAlerts({'Tomato': tomatoAt(90, '2026-12-02')}, notify: fake), 0);

      // New day's price, still above target: notify again.
      expect(await service.checkAlerts({'Tomato': tomatoAt(92, '2026-12-03')}, notify: fake), 1);

      // Drops below target: nothing; then crosses back above: notify again.
      expect(await service.checkAlerts({'Tomato': tomatoAt(80, '2026-12-04')}, notify: fake), 0);
      expect(await service.checkAlerts({'Tomato': tomatoAt(92, '2026-12-04')}, notify: fake), 1);

      // No real price for the crop: nothing.
      expect(await service.checkAlerts({}, notify: fake), 0);
      expect(sent, hasLength(3));
    });
  });
}


// ── PriceAlertService.checkAlerts: notify once per new price ──────────────
CropModel tomatoAt(double price, String date) =>
    CropModel.realByName([
      {'name': 'Tomato', 'price': price, 'priceDate': date, 'unit': 'PKR/kg'},
    ], city: 'Lahore')['Tomato']!;
