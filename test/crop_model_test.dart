import 'package:flutter_test/flutter_test.dart';
import 'package:pricewatch_pk/models/crop_model.dart';

void main() {
  // Shape of a real crops/{crop} document written by the scraper.
  final Map<String, dynamic> tomatoDoc = {
    'name': 'Tomato',
    'price': 80.0,
    'previousPrice': 82.0,
    'vendorPrice': 90.0,
    'trend': 'down',
    'unit': 'PKR/kg',
    'priceDate': '2026-11-27',
    'cityPrices': {
      'Lahore': {'price': 85.0, 'min': 80.0, 'max': 90.0},
      'Multan': {'price': 77.0, 'min': 76.0, 'max': 85.0},
    },
    'previousCityPrices': {'Lahore': 80.0, 'Multan': 77.0},
    'vendorCityPrices': {'Lahore': {'price': 95.0}},
  };

  group('CropModel.forCity', () {
    test('uses the city price, its own previous price and its own vendor price', () {
      final crop = CropModel.fromMap(tomatoDoc).forCity('Lahore');
      expect(crop.price, 85.0);
      expect(crop.previousPrice, 80.0);
      expect(crop.trend, 'up'); // 80 -> 85 is +6.25%
      expect(crop.vendorPrice, 95.0);
      expect(crop.priceCity, 'Lahore');
      expect(crop.scopeLabel(), 'Lahore');
    });

    test('flat city price is stable even when the average went down', () {
      final crop = CropModel.fromMap(tomatoDoc).forCity('Multan');
      expect(crop.price, 77.0);
      expect(crop.trend, 'stable');
      // No Multan retail price: falls back to the average vendor price.
      expect(crop.vendorPrice, 90.0);
    });

    test('city without a price that day keeps the average, labelled Avg', () {
      final crop = CropModel.fromMap(tomatoDoc).forCity('Rawalpindi');
      expect(crop.price, 80.0);
      expect(crop.trend, 'down');
      expect(crop.priceCity, isNull);
      expect(crop.scopeLabel(), 'Avg');
    });

    test('sample data is never city-adjusted or flagged overpriced', () {
      final sample = CropModel.fromMap({'name': 'Wheat', 'price': 100.0, 'vendorPrice': 200.0});
      expect(sample.isSample, isTrue);
      expect(sample.forCity('Lahore').priceCity, isNull);
      expect(sample.isOverpriced, isFalse);
      expect(sample.scopeLabel(), '');
    });

    test('overpriced only at 40% or more above official', () {
      final at39 = CropModel.fromMap({...tomatoDoc, 'price': 100.0, 'vendorPrice': 139.0});
      final at40 = CropModel.fromMap({...tomatoDoc, 'price': 100.0, 'vendorPrice': 140.0});
      expect(at39.isOverpriced, isFalse);
      expect(at40.isOverpriced, isTrue);
    });
  });
}
