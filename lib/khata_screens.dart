// lib/khata_screens.dart
// Customer: My Khata.  Retailer: customer list + per-customer ledger + repayments.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'billing_screens.dart' show showAddCustomerDialog, shareCustomerStatement;
import 'khata.dart';
import 'product.dart';
import 'shop_screens.dart' show shopProvider;
import 'statement_service.dart';

final _dateFmt = DateFormat('d MMM y, h:mm a');

class _Ledger extends StatelessWidget {
  const _Ledger(this.entries);
  final List<KhataEntry> entries;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: Text('No transactions yet.')),
      );
    }
    return Column(children: [
      for (final e in entries)
        ListTile(
          leading: CircleAvatar(
            backgroundColor: (e.isDebit ? Colors.red : Colors.green).withValues(alpha: 0.12),
            child: Icon(e.isDebit ? Icons.arrow_upward : Icons.arrow_downward,
                color: e.isDebit ? Colors.red.shade700 : Colors.green.shade700, size: 20),
          ),
          title: Text(e.description),
          subtitle: e.createdAt == null ? null : Text(_dateFmt.format(e.createdAt!)),
          trailing: Text(
            '${e.isDebit ? '+' : '−'}${formatPaise(e.amountPaise)}',
            style: TextStyle(
                fontWeight: FontWeight.w600,
                color: e.isDebit ? Colors.red.shade700 : Colors.green.shade700),
          ),
        ),
    ]);
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.title, this.subtitle, required this.duePaise});
  final String title;
  final String? subtitle;
  final int duePaise;

  @override
  Widget build(BuildContext context) => Card(
        color: duePaise > 0
            ? Theme.of(context).colorScheme.errorContainer
            : Theme.of(context).colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.bodyMedium),
            if (subtitle != null) Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Text(formatPaise(duePaise), style: Theme.of(context).textTheme.headlineMedium),
            Text(duePaise > 0 ? 'Outstanding Udhar' : 'No outstanding balance'),
          ]),
        ),
      );
}

// ───────────────────────── Retailer: customers ─────────────────────────

class RetailerCustomersScreen extends ConsumerStatefulWidget {
  const RetailerCustomersScreen({super.key});
  @override
  ConsumerState<RetailerCustomersScreen> createState() => _RetailerCustomersState();
}

class _RetailerCustomersState extends ConsumerState<RetailerCustomersScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final customers = ref.watch(customersProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Customers & Khata')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showAddCustomerDialog(context, ref),
        icon: const Icon(Icons.person_add),
        label: const Text('Add customer'),
      ),
      body: customers.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not load customers.\n$e')),
        data: (all) {
          final totalDue = all.fold<int>(0, (s, c) => s + c.totalDuePaise);
          final q = _query.toLowerCase();
          final shown = all
              .where((c) => c.name.toLowerCase().contains(q) || c.phone.contains(q))
              .toList();
          return ListView(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: _BalanceCard(
                title: 'Total outstanding',
                subtitle: '${all.length} customers',
                duePaise: totalDue,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search name or phone',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v.trim()),
              ),
            ),
            if (shown.isEmpty)
              const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No customers.'))),
            for (final c in shown)
              ListTile(
                onTap: () => context.push('/retailer/customers/${c.uid}'),
                leading: const CircleAvatar(child: Icon(Icons.person)),
                title: Text(c.name),
                subtitle: Text(c.phone),
                trailing: Text(
                  c.totalDuePaise > 0 ? formatPaise(c.totalDuePaise) : 'Settled',
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: c.totalDuePaise > 0 ? Colors.red.shade700 : Colors.green.shade700),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

// ───────────────────────── Retailer: one customer's ledger ─────────────────────────

class CustomerLedgerScreen extends ConsumerWidget {
  const CustomerLedgerScreen({super.key, required this.customerId});
  final String customerId;

  Future<void> _recordRepayment(BuildContext context, WidgetRef ref, KhataCustomer c) async {
    final amount = TextEditingController();
    final note = TextEditingController();
    final paise = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Record repayment'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${c.name} owes ${formatPaise(c.totalDuePaise)}'),
          const SizedBox(height: 12),
          TextField(
            controller: amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
            decoration: const InputDecoration(
                labelText: 'Amount received', prefixText: '₹ ', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: note,
            decoration: const InputDecoration(
                labelText: 'Note (optional)', border: OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final v = double.tryParse(amount.text);
              if (v == null || v <= 0) return;
              Navigator.pop(ctx, (v * 100).round());
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final noteText = note.text.trim();
    amount.dispose();
    note.dispose();
    if (paise == null || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(khataServiceProvider).recordRepayment(
            customerId: c.uid,
            amountPaise: paise,
            note: noteText,
          );
      messenger.showSnackBar(SnackBar(content: Text('Recorded ${formatPaise(paise)}.')));
    } on StateError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not save. Try again.')));
    }
  }

  /// Opens WhatsApp or SMS with the customer's statement pre-filled.
  Future<void> _sendStatement(
    BuildContext context,
    WidgetRef ref,
    KhataCustomer c,
    List<KhataEntry> entries, {
    required bool whatsapp,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    if (c.phone.trim().isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('This customer has no phone number.')));
      return;
    }
    final message = buildStatement(
      shopName: ref.read(shopProvider).value?.name ?? 'our shop',
      customerName: c.name,
      duePaise: c.totalDuePaise,
      entries: entries,
    );
    final ok = whatsapp ? await openWhatsApp(c.phone, message) : await openSms(c.phone, message);
    if (!ok) {
      messenger.showSnackBar(SnackBar(
          content: Text(whatsapp
              ? 'Could not open WhatsApp. Is it installed?'
              : 'Could not open the SMS app.')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customers = ref.watch(customersProvider);
    final entries = ref.watch(khataEntriesProvider(customerId));

    return Scaffold(
      appBar: AppBar(title: const Text('Customer Khata')),
      body: customers.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (list) {
          final match = list.where((c) => c.uid == customerId);
          if (match.isEmpty) return const Center(child: Text('Customer not found.'));
          final c = match.first;
          return ListView(padding: const EdgeInsets.all(16), children: [
            _BalanceCard(title: c.name, subtitle: c.phone, duePaise: c.totalDuePaise),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: c.totalDuePaise > 0 ? () => _recordRepayment(context, ref, c) : null,
              icon: const Icon(Icons.payments_outlined),
              label: const Text('Record repayment'),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _sendStatement(context, ref, c, entries.value ?? const [],
                      whatsapp: true),
                  icon: const Icon(Icons.chat_outlined),
                  label: const Text('WhatsApp'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _sendStatement(context, ref, c, entries.value ?? const [],
                      whatsapp: false),
                  icon: const Icon(Icons.sms_outlined),
                  label: const Text('SMS'),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => context.push('/retailer/bills/new?customer=${c.uid}'),
                  icon: const Icon(Icons.receipt),
                  label: const Text('New bill'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => shareCustomerStatement(context, ref, c),
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('Statement'),
                ),
              ),
            ]),
            const SizedBox(height: 16),
            Text('Transactions', style: Theme.of(context).textTheme.titleMedium),
            entries.when(
              loading: () => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator())),
              error: (e, _) => Text('Could not load ledger.\n$e'),
              data: (e) => _Ledger(e),
            ),
          ]);
        },
      ),
    );
  }
}
