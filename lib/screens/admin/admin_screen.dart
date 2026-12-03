import 'package:flutter/material.dart';

import '../../models/crop_model.dart';
import '../../services/admin_service.dart';
import '../../services/firestore_service.dart';
import '../../utils/colors.dart';
import '../../utils/constants.dart';

/// Admin panel: review queue for scraped prices, anomaly log and scraper runs.
/// Only usable by admins (role "admin" on their profile); Firestore rules
/// enforce the same on the server.
class AdminScreen extends StatelessWidget {
  static const String routeName = '/admin';

  const AdminScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AdminService admin = AdminService();
    return StreamBuilder<bool>(
      stream: admin.watchIsAdmin(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Scaffold(body: Center(child: CircularProgressIndicator(color: kPrimaryColor)));
        }
        if (snapshot.data != true) {
          return Scaffold(
            appBar: AppBar(title: const Text('Admin Panel'), backgroundColor: kPrimaryColor, foregroundColor: Colors.white),
            body: const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text('This area is for admins only.', style: TextStyle(color: kTextLight, fontSize: 15)),
              ),
            ),
          );
        }
        return DefaultTabController(
          length: 3,
          child: Scaffold(
            backgroundColor: kBackgroundColor,
            appBar: AppBar(
              title: const Text('Admin Panel'),
              backgroundColor: kPrimaryColor,
              foregroundColor: Colors.white,
              bottom: const TabBar(
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white70,
                indicatorColor: kHighlightColor,
                tabs: [
                  Tab(icon: Icon(Icons.fact_check_outlined), text: 'Approvals'),
                  Tab(icon: Icon(Icons.warning_amber_rounded), text: 'Anomalies'),
                  Tab(icon: Icon(Icons.history_rounded), text: 'Scraper runs'),
                ],
              ),
            ),
            body: TabBarView(
              children: [
                _ApprovalsTab(admin: admin),
                _AnomaliesTab(admin: admin),
                _RunsTab(admin: admin),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ── Helpers ─────────────────────────────────────────────────────────────────

String _unit(String crop) => kPerKgCrops.contains(crop) ? 'per kg' : 'per 40kg';

String _money(num? v) => v == null ? '—' : 'PKR ${v.toStringAsFixed(v >= 1000 ? 0 : 1)}';

String _pct(num? v) => v == null ? '—' : '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)}%';

num? _price(dynamic part) => part is Map ? part['price'] as num? : null;

Widget _chip(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
      child: Text(text, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w800)),
    );

Widget _card({required Widget child, Color? border}) => Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: border == null ? null : Border.all(color: border, width: 1.4),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 10, offset: const Offset(0, 4))],
      ),
      child: child,
    );

Widget _empty(IconData icon, String title, String subtitle) => Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 56, color: kSecondaryColor.withValues(alpha: 0.6)),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(color: kTextDark, fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: kTextLight, fontSize: 13)),
        ]),
      ),
    );

Widget _error(Object? e) => _empty(Icons.lock_outline, 'Could not load', '$e');

// ── Approvals ───────────────────────────────────────────────────────────────

class _ApprovalsTab extends StatelessWidget {
  final AdminService admin;
  const _ApprovalsTab({required this.admin});

  Future<String?> _askNote(BuildContext context, String title, String action) async {
    final controller = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: controller, decoration: const InputDecoration(labelText: 'Note (optional)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: kPrimaryColor), onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    );
    return ok == true ? controller.text : null;
  }

  Future<void> _edit(BuildContext context, Map<String, dynamic> r) async {
    final String crop = '${r['crop']}';
    final priceCtrl = TextEditingController(text: _price(r['official'])?.toString() ?? '');
    final noteCtrl = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Correct $crop (${r['date']})'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: priceCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: 'Official price (PKR ${_unit(crop)})', prefixIcon: const Icon(Icons.currency_rupee)),
          ),
          const SizedBox(height: 8),
          TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Reason (optional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: kPrimaryColor), onPressed: () => Navigator.pop(ctx, true), child: const Text('Save & approve')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final double? price = double.tryParse(priceCtrl.text.trim());
    if (price == null || price <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a valid price')));
      return;
    }
    await _run(context, () => admin.approve(r, correctedPrice: price, note: noteCtrl.text), 'Corrected and approved');
  }

  Future<void> _run(BuildContext context, Future<void> Function() action, String done) async {
    try {
      await action();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$done. Goes live with the next scraper run.')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: admin.watchPending(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return _error(snapshot.error);
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: kPrimaryColor));
        final pending = snapshot.data!;
        if (pending.isEmpty) {
          return _empty(Icons.verified_rounded, 'Nothing to review',
              'Every recent price passed the automatic checks and went live.');
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(children: [
              Expanded(
                child: Text('${pending.length} waiting for review',
                    style: const TextStyle(color: kTextDark, fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: kPrimaryColor),
                icon: const Icon(Icons.done_all_rounded),
                label: const Text('Approve all'),
                onPressed: () async {
                  final note = await _askNote(context, 'Approve all ${pending.length}?', 'Approve all');
                  if (note != null && context.mounted) {
                    await _run(context, () => admin.approveAll(pending), 'Approved ${pending.length}');
                  }
                },
              ),
            ]),
            const Text('Approved prices go live with the next scraper run (3 times a day).',
                style: TextStyle(color: kTextLight, fontSize: 12)),
            const SizedBox(height: 12),
            for (final r in pending) _PendingCard(
              record: r,
              onApprove: () => _run(context, () => admin.approve(r), 'Approved'),
              onEdit: () => _edit(context, r),
              onReject: () async {
                final note = await _askNote(context, 'Reject ${r['crop']} (${r['date']})?', 'Reject');
                if (note != null && context.mounted) {
                  await _run(context, () => admin.reject(r, note: note), 'Rejected');
                }
              },
            ),
          ],
        );
      },
    );
  }
}

class _PendingCard extends StatelessWidget {
  final Map<String, dynamic> record;
  final VoidCallback onApprove;
  final VoidCallback onEdit;
  final VoidCallback onReject;

  const _PendingCard({required this.record, required this.onApprove, required this.onEdit, required this.onReject});

  @override
  Widget build(BuildContext context) {
    final String crop = '${record['crop']}';
    final List flags = (record['flags'] as List?) ?? const [];
    final num? official = _price(record['official']);
    final num? vendor = _price(record['vendor']);
    final official0 = record['official'];
    final String scope = official0 is Map && official0['priceScope'] == 'punjab' ? 'Punjab-wide' : '5-city average';

    return _card(
      border: Colors.orange.shade300,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('$crop · ${record['date']}',
                style: const TextStyle(color: kTextDark, fontSize: 15, fontWeight: FontWeight.w800)),
          ),
          _chip('PENDING', Colors.orange.shade800),
        ]),
        const SizedBox(height: 8),
        Text('Official: ${_money(official)} ${_unit(crop)} ($scope)', style: const TextStyle(color: kTextDark, fontWeight: FontWeight.w600)),
        Text('Previous: ${_money(record['previousPrice'] as num?)} · change ${_pct(record['changePercent'] as num?)}',
            style: const TextStyle(color: kTextLight, fontSize: 12)),
        if (vendor != null)
          Text('Retail: ${_money(vendor)} (${_pct(record['deviationPercent'] as num?)} vs official)',
              style: const TextStyle(color: kTextLight, fontSize: 12)),
        if (flags.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final f in flags)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.flag_rounded, size: 14, color: Colors.red.shade400),
                const SizedBox(width: 4),
                Expanded(child: Text('$f', style: TextStyle(color: Colors.red.shade700, fontSize: 12))),
              ]),
            ),
        ],
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kSecondaryColor),
              onPressed: onApprove,
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('Approve'),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.outlined(tooltip: 'Correct price', onPressed: onEdit, icon: const Icon(Icons.edit_rounded)),
          const SizedBox(width: 4),
          IconButton.outlined(
            tooltip: 'Reject',
            onPressed: onReject,
            icon: Icon(Icons.close_rounded, color: Colors.red.shade600),
          ),
        ]),
      ]),
    );
  }
}

// ── Anomalies ───────────────────────────────────────────────────────────────

class _AnomaliesTab extends StatelessWidget {
  final AdminService admin;
  const _AnomaliesTab({required this.admin});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Retail markup now', style: TextStyle(color: kTextDark, fontSize: 16, fontWeight: FontWeight.w800)),
        Text('Retail vs official wholesale (city average). "Overpriced" at ${kOverpricedThresholdPercent.toStringAsFixed(0)}% or more.',
            style: const TextStyle(color: kTextLight, fontSize: 12)),
        const SizedBox(height: 10),
        StreamBuilder<List<Map<String, dynamic>>>(
          stream: FirestoreService().watchCropsCombined(),
          builder: (context, snapshot) {
            final crops = CropModel.realByName(snapshot.data, city: '').values.toList()
              ..sort((a, b) => b.deviationPercent.compareTo(a.deviationPercent));
            if (crops.isEmpty) return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
            return _card(
              child: Column(children: [
                for (final c in crops)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Text(c.imageEmoji, style: const TextStyle(fontSize: 18)),
                      const SizedBox(width: 8),
                      Expanded(child: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                      Text(_pct(c.deviationPercent),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: c.isOverpriced ? Colors.red.shade700 : kTextDark,
                          )),
                      if (c.isOverpriced) ...[const SizedBox(width: 6), _chip('OVERPRICED', Colors.red.shade700)],
                    ]),
                  ),
              ]),
            );
          },
        ),
        const SizedBox(height: 18),
        const Text('Data-quality flags (last 14 days)', style: TextStyle(color: kTextDark, fontSize: 16, fontWeight: FontWeight.w800)),
        const Text('Values the scraper dropped or held: likely typos on AMIS, big jumps, partial days.',
            style: TextStyle(color: kTextLight, fontSize: 12)),
        const SizedBox(height: 10),
        StreamBuilder<List<Map<String, dynamic>>>(
          stream: admin.watchRecent(),
          builder: (context, snapshot) {
            if (snapshot.hasError) return _error(snapshot.error);
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final flagged = snapshot.data!.where((r) => ((r['flags'] as List?) ?? const []).isNotEmpty).toList();
            if (flagged.isEmpty) {
              return _card(child: const Text('No flags in the last 14 days.', style: TextStyle(color: kTextLight)));
            }
            return Column(children: [
              for (final r in flagged)
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                        child: Text('${r['crop']} · ${r['date']}',
                            style: const TextStyle(fontWeight: FontWeight.w800, color: kTextDark)),
                      ),
                      _statusChip('${r['status']}'),
                    ]),
                    const SizedBox(height: 6),
                    for (final f in (r['flags'] as List))
                      Text('• $f', style: const TextStyle(color: kTextLight, fontSize: 12)),
                    if (r['adminNote'] != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('Admin: ${r['adminNote']}', style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic)),
                      ),
                  ]),
                ),
            ]);
          },
        ),
      ],
    );
  }

  Widget _statusChip(String status) => switch (status) {
        'approved' => _chip('APPROVED', Colors.green.shade700),
        'rejected' => _chip('REJECTED', Colors.red.shade700),
        _ => _chip('PENDING', Colors.orange.shade800),
      };
}

// ── Scraper runs ────────────────────────────────────────────────────────────

class _RunsTab extends StatelessWidget {
  final AdminService admin;
  const _RunsTab({required this.admin});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: admin.watchRuns(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return _error(snapshot.error);
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: kPrimaryColor));
        final runs = snapshot.data!;
        if (runs.isEmpty) return _empty(Icons.history_rounded, 'No runs yet', 'The scraper logs each run here.');
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('The scraper runs 3 times a day on GitHub Actions. Each run re-checks the last 3 days.',
                style: TextStyle(color: kTextLight, fontSize: 12)),
            const SizedBox(height: 10),
            for (final r in runs) _RunCard(run: r),
          ],
        );
      },
    );
  }
}

class _RunCard extends StatelessWidget {
  final Map<String, dynamic> run;
  const _RunCard({required this.run});

  @override
  Widget build(BuildContext context) {
    final String status = '${run['status']}';
    final Color color = switch (status) {
      'ok' => Colors.green.shade700,
      'partial' => Colors.orange.shade800,
      _ => Colors.red.shade700,
    };
    final List errors = (run['errors'] as List?) ?? const [];
    final List warnings = (run['warnings'] as List?) ?? const [];
    final List days = (run['days'] as List?) ?? const [];
    final String started = '${run['startedAt'] ?? ''}'.replaceFirst('T', ' ');
    final String when = started.length >= 16 ? started.substring(0, 16) : started;

    return _card(
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: Row(children: [
            Expanded(child: Text('$when PKT', style: const TextStyle(fontWeight: FontWeight.w800, color: kTextDark))),
            _chip(status.toUpperCase(), color),
          ]),
          subtitle: Text(
            '${days.isEmpty ? '' : '${days.first} → ${days.last} · '}'
            '${(run['published'] as List?)?.length ?? 0} published · '
            '${(run['pendingApproval'] as List?)?.length ?? 0} held · '
            '${errors.length} errors${run['dryRun'] == true ? ' · dry run' : ''}',
            style: const TextStyle(color: kTextLight, fontSize: 12),
          ),
          children: [
            if (errors.isEmpty && warnings.isEmpty)
              const Align(alignment: Alignment.centerLeft, child: Text('No errors or warnings.', style: TextStyle(color: kTextLight, fontSize: 12))),
            for (final e in errors.take(15))
              Align(alignment: Alignment.centerLeft, child: Text('✖ $e', style: TextStyle(color: Colors.red.shade700, fontSize: 12))),
            for (final w in warnings.take(15))
              Align(alignment: Alignment.centerLeft, child: Text('⚠ $w', style: const TextStyle(color: kTextLight, fontSize: 12))),
          ],
        ),
      ),
    );
  }
}
