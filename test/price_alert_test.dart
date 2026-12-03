import 'package:flutter_test/flutter_test.dart';
import 'package:pricewatch_pk/models/crop_model.dart';
import 'package:pricewatch_pk/models/price_alert_model.dart';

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
}
