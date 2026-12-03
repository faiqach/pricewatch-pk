import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/crop_model.dart';

import '../models/price_alert_model.dart';
import '../services/notification_service.dart';

class PriceAlertService {
  static const String _storageKey = 'price_alerts';
  static PriceAlertService? _instance;

  PriceAlertService._();
  static PriceAlertService get instance => _instance ??= PriceAlertService._();

  List<PriceAlertModel> _alerts = [];
  bool _loaded = false;

  List<PriceAlertModel> get alerts => List.unmodifiable(_alerts);
  int get activeCount => _alerts.where((a) => a.enabled).length;
  bool get hasActiveAlerts => _alerts.any((a) => a.enabled);

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final String? jsonStr = prefs.getString(_storageKey);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        _alerts = PriceAlertModel.listFromJson(jsonStr);
      } catch (_) {
        _alerts = [];
      }
    }
    _loaded = true;
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, PriceAlertModel.listToJson(_alerts));
  }

  Future<void> addAlert(PriceAlertModel alert) async {
    await load();
    _alerts.add(alert);
    await _save();
  }

  Future<void> removeAlert(String id) async {
    await load();
    _alerts.removeWhere((a) => a.id == id);
    await _save();
  }

  Future<void> toggleAlert(String id) async {
    await load();
    final idx = _alerts.indexWhere((a) => a.id == id);
    if (idx != -1) {
      _alerts[idx] = _alerts[idx].copyWith(enabled: !_alerts[idx].enabled);
      await _save();
    }
  }

  // Which price each alert last notified about: alertId -> "date|price".
  // Lets us notify once per new price instead of on every app open.
  static const String _notifiedKey = 'price_alerts_notified';
  Map<String, String>? _notified;

  Future<Map<String, String>> _loadNotified() async {
    if (_notified != null) return _notified!;
    final prefs = await SharedPreferences.getInstance();
    final String? raw = prefs.getString(_notifiedKey);
    try {
      _notified = raw == null ? {} : Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      _notified = {};
    }
    return _notified!;
  }

  Future<void> _saveNotified() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_notifiedKey, jsonEncode(_notified ?? {}));
  }

  /// Checks enabled alerts against real prices ([live] from
  /// `CropModel.realByName`) and shows a phone notification for each alert
  /// whose target is met by a price it hasn't notified about yet.
  /// Returns how many notifications were shown. [notify] is replaceable for tests.
  Future<int> checkAlerts(
    Map<String, CropModel> live, {
    Future<void> Function({required int id, required String title, required String body})? notify,
  }) async {
    final sendNotification = notify ?? NotificationService.instance.show;
    await load();
    final Map<String, String> notified = await _loadNotified();
    // Forget alerts that were deleted.
    notified.removeWhere((id, _) => !_alerts.any((a) => a.id == id));

    int shown = 0;
    for (final alert in _alerts) {
      if (!alert.enabled) continue;
      final CropModel? crop = live[alert.commodityName];
      if (crop == null) continue; // no real price for this crop

      if (!alert.isTriggeredBy(crop.price)) {
        // Target no longer met: allow a new notification if it's met again.
        notified.remove(alert.id);
        continue;
      }

      final String signature =
          '${crop.priceDate?.toIso8601String().substring(0, 10)}|${crop.price}';
      if (notified[alert.id] == signature) continue; // already told about this price

      final String unit = crop.unit == 'PKR/kg' ? 'per kg' : 'per 40kg';
      final String where = crop.priceCity == null ? 'city average' : crop.priceCity!;
      await sendNotification(
        id: alert.id.hashCode & 0x7fffffff,
        title: '🔔 ${alert.commodityName}: PKR ${crop.price.toStringAsFixed(0)} $unit',
        body: '${alert.commodityName} is now PKR ${crop.price.toStringAsFixed(0)} $unit ($where). '
            'Your alert: ${alert.condition} PKR ${alert.targetPrice.toStringAsFixed(0)}.',
      );
      notified[alert.id] = signature;
      shown++;
    }
    await _saveNotified();
    return shown;
  }
}
