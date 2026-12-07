// lib/shop_screens.dart
// Shop info, home summary, sales reports and shop settings.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'backup_status.dart';
import 'billing.dart';
import 'khata.dart';
import 'main.dart' show firestoreProvider, kShopId;
import 'product.dart';

// ───────────────────────── Shop info ─────────────────────────

class ShopInfo {
  const ShopInfo({this.name = 'My Shop', this.phone = '', this.address = ''});
  final String name, phone, address;
}

final shopProvider = StreamProvider<ShopInfo>((ref) {
  return ref
      .watch(firestoreProvider)
      .collection('shops')
      .doc(kShopId)
      .snapshots()
      .map((d) {
    final m = d.data();
    if (m == null) return const ShopInfo();
    final name = (m['shopName'] as String?)?.trim() ?? '';
    return ShopInfo(
      name: name.isEmpty ? 'My Shop' : name,
      phone: (m['phone'] as String?) ?? '',
      address: (m['address'] as String?) ?? '',
    );
  });
});

// ───────────────────────── Home summary ─────────────────────────

class SummaryCard extends ConsumerWidget {
  const SummaryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bills = ref.watch(billsProvider).value ?? const <Bill>[];
    final customers = ref.watch(customersProvider).value ?? const <KhataCustomer>[];
    final now = DateTime.now();

    bool isToday(DateTime d) =>
        d.year == now.year && d.month == now.month && d.day == now.day;

    final today = bills.where((b) => !b.cancelled && isToday(b.date)).toList();
    final todaySales = today.fold<int>(0, (s, b) => s + b.totalPaise);
    final outstanding = customers.fold<int>(0, (s, c) => s + c.totalDuePaise);

    Widget stat(String label, String value, IconData icon, String route) => Expanded(
          child: Card(
            child: InkWell(
              onTap: () => context.push(route),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
                child: Column(children: [
                  Icon(icon, size: 22),
                  const SizedBox(height: 6),
                  FittedBox(
                      child: Text(value,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                  const SizedBox(height: 2),
                  Text(label,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
            ),
          ),
        );

    return Row(children: [
      stat("Today's sales", formatPaise(todaySales), Icons.trending_up, '/retailer/hisab'),
      stat('Bills today', '${today.length}', Icons.receipt_long, '/retailer/bills'),
      stat('Udhar to collect', formatPaise(outstanding), Icons.menu_book,
          '/retailer/customers'),
    ]);
  }
}

// ───────────────────────── Sales reports ─────────────────────────

class _Bucket {
  _Bucket(this.date);
  final DateTime date;
  int count = 0, total = 0, paid = 0, udhar = 0;
}

class SalesReportsScreen extends ConsumerStatefulWidget {
  const SalesReportsScreen({super.key});
  @override
  ConsumerState<SalesReportsScreen> createState() => _SalesReportsState();
}

class _SalesReportsState extends ConsumerState<SalesReportsScreen> {
  bool _monthly = false;

  @override
  Widget build(BuildContext context) {
    final bills = ref.watch(billsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Sales Reports')),
      body: bills.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not load bills.\n$e')),
        data: (all) {
          final keyFmt = DateFormat(_monthly ? 'yyyy-MM' : 'yyyy-MM-dd');
          final labelFmt = DateFormat(_monthly ? 'MMMM y' : 'EEE, d MMM y');
          final buckets = <String, _Bucket>{};
          for (final b in all.where((b) => !b.cancelled)) {
            final k = buckets.putIfAbsent(keyFmt.format(b.date), () => _Bucket(b.date));
            k.count++;
            k.total += b.totalPaise;
            k.paid += b.paidPaise;
            k.udhar += b.udharPaise;
          }
          final keys = buckets.keys.toList()..sort((a, b) => b.compareTo(a));
          final rows = keys.take(_monthly ? 12 : 31).map((k) => buckets[k]!).toList();
          final totalSales = rows.fold<int>(0, (s, b) => s + b.total);
          final totalBills = rows.fold<int>(0, (s, b) => s + b.count);

          return ListView(padding: const EdgeInsets.all(16), children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Daily')),
                ButtonSegment(value: true, label: Text('Monthly')),
              ],
              selected: {_monthly},
              onSelectionChanged: (s) => setState(() => _monthly = s.first),
            ),
            const SizedBox(height: 12),
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_monthly ? 'Last 12 months' : 'Last 31 days with sales'),
                  const SizedBox(height: 4),
                  Text(formatPaise(totalSales),
                      style: Theme.of(context).textTheme.headlineSmall),
                  Text('$totalBills bills'),
                ]),
              ),
            ),
            const SizedBox(height: 8),
            if (rows.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(32), child: Center(child: Text('No bills yet.'))),
            for (final b in rows)
              Card(
                child: ListTile(
                  title: Text(labelFmt.format(b.date)),
                  subtitle: Text(
                      '${b.count} bills  •  Paid ${formatPaise(b.paid)}  •  Udhar ${formatPaise(b.udhar)}'),
                  trailing: Text(formatPaise(b.total),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            const SizedBox(height: 8),
            Text('Cancelled bills are left out.',
                style: Theme.of(context).textTheme.bodySmall),
          ]);
        },
      ),
    );
  }
}

// ───────────────────────── Shop settings ─────────────────────────

class ShopSettingsScreen extends ConsumerStatefulWidget {
  const ShopSettingsScreen({super.key});
  @override
  ConsumerState<ShopSettingsScreen> createState() => _ShopSettingsState();
}

class _ShopSettingsState extends ConsumerState<ShopSettingsScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  bool _loaded = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(firestoreProvider).collection('shops').doc(kShopId).set({
        'shopName': _name.text.trim(),
        'phone': _phone.text.trim(),
        'address': _address.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      messenger.showSnackBar(const SnackBar(content: Text('Shop settings saved.')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not save. Try again.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shop = ref.watch(shopProvider);
    if (!_loaded && shop.hasValue) {
      final s = shop.value!;
      _name.text = s.name == 'My Shop' ? '' : s.name;
      _phone.text = s.phone;
      _address.text = s.address;
      _loaded = true;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Shop Settings')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _form,
                child: Column(children: [
                  TextFormField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                        labelText: 'Shop name (shown on invoices)',
                        border: OutlineInputBorder()),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Enter shop name' : null,
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                        labelText: 'Shop phone', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _address,
                    maxLines: 2,
                    decoration: const InputDecoration(
                        labelText: 'Shop address', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _busy ? null : _save,
                      child: _busy
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Save'),
                    ),
                  ),
                  const BackupStatusCard(),
                ]),
              ),
            ),
    );
  }
}
