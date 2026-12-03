import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../utils/constants.dart';

/// Data access for the admin panel.
///
/// Admins are users whose `users/{uid}` profile has `role: "admin"` (set in the
/// Firebase console; the app can't grant it). Firestore rules only let admins
/// read the review queue / scraper logs and record review decisions.
///
/// Review decisions go live with the next scraper run: the scraper is the only
/// writer of `crops` / `market_prices`, so publishing logic lives in one place.
class AdminService {
  AdminService({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : _db = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  /// Emits true while the signed-in user is an admin.
  Stream<bool> watchIsAdmin() {
    final String? uid = _auth.currentUser?.uid;
    if (uid == null) return Stream.value(false);
    return _db
        .collection('users')
        .doc(uid)
        .snapshots()
        .map((snap) => snap.data()?['role'] == 'admin')
        .handleError((_) => false);
  }

  /// Records waiting for a decision, newest day first.
  Stream<List<Map<String, dynamic>>> watchPending() {
    return _db
        .collection('scraped_prices')
        .where('status', isEqualTo: 'pending_approval')
        .snapshots()
        .map((snap) => _withIds(snap.docs)
          ..sort((a, b) => '${b['date']}'.compareTo('${a['date']}')));
  }

  /// All scraped records from the last [days] days (for the anomaly log).
  Stream<List<Map<String, dynamic>>> watchRecent({int days = 14}) {
    final String since = DateTime.now()
        .subtract(Duration(days: days))
        .toIso8601String()
        .substring(0, 10);
    return _db
        .collection('scraped_prices')
        .where('date', isGreaterThanOrEqualTo: since)
        .snapshots()
        .map((snap) => _withIds(snap.docs)
          ..sort((a, b) => '${b['date']}'.compareTo('${a['date']}')));
  }

  /// Latest scraper runs, newest first.
  Stream<List<Map<String, dynamic>>> watchRuns({int limit = 20}) {
    return _db
        .collection('scraper_runs')
        .orderBy('loggedAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snap) => _withIds(snap.docs));
  }

  /// Approves a record. With [correctedPrice], also replaces the official
  /// price (and recomputes the retail markup / overpriced flag to match).
  Future<void> approve(Map<String, dynamic> record, {double? correctedPrice, String? note}) {
    final Map<String, dynamic> update = {
      ..._decision('approved', note),
    };
    final official = record['official'];
    if (correctedPrice != null && official is Map) {
      update['official'] = {...Map<String, dynamic>.from(official), 'price': correctedPrice};
      update['editedByAdmin'] = true;
      final vendor = record['vendor'];
      final num? vendorPrice = vendor is Map ? vendor['price'] as num? : null;
      if (vendorPrice != null && correctedPrice > 0) {
        final double deviation = (vendorPrice - correctedPrice) / correctedPrice * 100;
        update['deviationPercent'] = double.parse(deviation.toStringAsFixed(2));
        update['isOverpriced'] = deviation >= kOverpricedThresholdPercent;
      }
    }
    return _db.collection('scraped_prices').doc(record['id'] as String).update(update);
  }

  /// Rejects a record: it will never be published.
  Future<void> reject(Map<String, dynamic> record, {String? note}) {
    return _db
        .collection('scraped_prices')
        .doc(record['id'] as String)
        .update(_decision('rejected', note));
  }

  /// Approves several records at once (no price changes).
  Future<void> approveAll(List<Map<String, dynamic>> records) async {
    final WriteBatch batch = _db.batch();
    for (final r in records) {
      batch.update(_db.collection('scraped_prices').doc(r['id'] as String), _decision('approved', null));
    }
    await batch.commit();
  }

  Map<String, dynamic> _decision(String status, String? note) => {
        'status': status,
        'reviewedBy': _auth.currentUser?.email ?? _auth.currentUser?.uid ?? 'admin',
        'reviewedAt': FieldValue.serverTimestamp(),
        if (note != null && note.trim().isNotEmpty) 'adminNote': note.trim(),
      };

  static List<Map<String, dynamic>> _withIds(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) =>
      [for (final d in docs) {...d.data(), 'id': d.id}];
}
