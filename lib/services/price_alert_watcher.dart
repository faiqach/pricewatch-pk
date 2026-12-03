import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/crop_model.dart';
import '../utils/city_provider.dart';
import 'firestore_service.dart';
import 'price_alert_service.dart';

/// Listens to live AMIS prices while the app is running and checks the
/// user's price alerts whenever new prices arrive (the daily scraper updates
/// Firestore, which pushes the change to the open app).
///
/// Runs only while the app is open or recently backgrounded; notifying with
/// the app fully closed would need server push (Firebase Cloud Messaging).
class PriceAlertWatcher {
  PriceAlertWatcher._();
  static final PriceAlertWatcher instance = PriceAlertWatcher._();

  StreamSubscription<List<Map<String, dynamic>>>? _subscription;

  void start() {
    _subscription ??= FirestoreService().watchCropsCombined().listen(
      _onPrices,
      onError: (_) {}, // offline / permission issues: just try on the next update
    );
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
  }

  Future<void> _onPrices(List<Map<String, dynamic>> docs) async {
    try {
      // Same city the user picked in the app (CityScope persists it here).
      final prefs = await SharedPreferences.getInstance();
      final String city = prefs.getString('selected_city') ?? CityNotifier.defaultCity;
      await PriceAlertService.instance.checkAlerts(CropModel.realByName(docs, city: city));
    } catch (_) {
      // Never let an alert check crash the app.
    }
  }
}
