// lib/billing_screens.dart
// Retailer: new bill, bills list, bill details + invoice, overall Hisab,
// and helpers for adding a customer and sharing a customer statement.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'billing.dart';
import 'invoice_pdf.dart';
import 'khata.dart';
import 'product.dart';
import 'product_screens.dart' show productsProvider;
import 'shop_screens.dart' show ShopInfo, shopProvider;

final _dateFmt = DateFormat('d MMM y');

int _paise(String s) {
  final v = double.tryParse(s);
  return v == null ? 0 : (v * 100).round();
}

// ───────────────────────── Add customer (no app account needed) ─────────────────────────

class _CustomerInput {
  _CustomerInput(this.name, this.phone);
  final String name, phone;
}

class _CustomerDialog extends StatefulWidget {
  const _CustomerDialog();
  @override
  State<_CustomerDialog> createState() => _CustomerDialogState();
}

class _CustomerDialogState extends State<_CustomerDialog> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter the customer name');
      return;
    }
    if (phone.isNotEmpty && !RegExp(r'^[6-9]\d{9}$').hasMatch(phone)) {
      setState(() => _error = 'Enter a valid 10-digit mobile number');
      return;
    }
    Navigator.pop(context, _CustomerInput(name, phone));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('New customer'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            maxLength: 10,
            decoration: InputDecoration(
                labelText: 'Mobile (optional, for WhatsApp/SMS)',
                prefixText: '+91 ',
                counterText: '',
                errorText: _error,
                border: const OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: const Text('Add')),
        ],
      );
}

/// Shows the dialog and creates the customer. Returns it, or null if cancelled.
Future<KhataCustomer?> showAddCustomerDialog(BuildContext context, WidgetRef ref) async {
  final input = await showDialog<_CustomerInput>(
      context: context, builder: (_) => const _CustomerDialog());
  if (input == null || !context.mounted) return null;
  final messenger = ScaffoldMessenger.of(context);
  try {
    final id = await ref
        .read(billServiceProvider)
        .createCustomer(name: input.name, phone: input.phone);
    messenger.showSnackBar(SnackBar(content: Text('${input.name} added.')));
    return KhataCustomer(uid: id, name: input.name, phone: input.phone, totalDuePaise: 0);
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('Could not add customer. Try again.')));
    return null;
  }
}

// ───────────────────────── Customer statement (PDF) ─────────────────────────

Future<void> shareCustomerStatement(
    BuildContext context, WidgetRef ref, KhataCustomer c) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final shop = ref.read(shopProvider).value ?? const ShopInfo();
    final allBills = await ref.read(billsProvider.future);
    final entries = await ref.read(khataEntriesProvider(c.uid).future);
    final bytes = await buildStatementPdf(
      shop: shop,
      customerName: c.name,
      customerPhone: c.phone,
      bills: allBills.where((b) => b.customerId == c.uid && !b.cancelled).toList(),
      entries: entries,
      duePaise: c.totalDuePaise,
    );
    await shareStatementPdf(bytes, c.name);
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('Could not create the statement.')));
  }
}

// ───────────────────────── Bills list ─────────────────────────

class BillsScreen extends ConsumerStatefulWidget {
  const BillsScreen({super.key});
  @override
  ConsumerState<BillsScreen> createState() => _BillsState();
}

class _BillsState extends ConsumerState<BillsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final bills = ref.watch(billsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Bills & Invoices')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/retailer/bills/new'),
        icon: const Icon(Icons.add),
        label: const Text('New bill'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search customer or bill number',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: bills.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Could not load bills.\n$e')),
            data: (all) {
              final shown = all
                  .where((b) =>
                      b.customerName.toLowerCase().contains(_query) ||
                      billLabel(b.billNo).contains(_query))
                  .toList();
              if (shown.isEmpty) {
                return Center(
                    child: Text(all.isEmpty ? 'No bills yet. Tap "New bill".' : 'No match.'));
              }
              return ListView.separated(
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: shown.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final b = shown[i];
                  return ListTile(
                    onTap: () => context.push('/retailer/bills/${b.id}'),
                    title: Text(
                      '#${billLabel(b.billNo)}  •  ${formatPaise(b.totalPaise)}',
                      style: TextStyle(
                          decoration: b.cancelled ? TextDecoration.lineThrough : null),
                    ),
                    subtitle: Text([
                      b.customerName.isEmpty ? 'Walk-in' : b.customerName,
                      _dateFmt.format(b.date),
                      if (b.udharPaise > 0 && !b.cancelled) 'Udhar ${formatPaise(b.udharPaise)}',
                    ].join('  •  ')),
                    trailing: b.cancelled
                        ? const Text('Cancelled', style: TextStyle(color: Colors.red))
                        : const Icon(Icons.chevron_right),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

// ───────────────────────── New bill ─────────────────────────

class _CustomerChoice {
  _CustomerChoice.customer(this.customer) : walkIn = false;
  _CustomerChoice.walkIn()
      : customer = null,
        walkIn = true;
  final KhataCustomer? customer;
  final bool walkIn;
}

class NewBillScreen extends ConsumerStatefulWidget {
  const NewBillScreen({super.key, this.customerId});
  final String? customerId; // preselect a customer
  @override
  ConsumerState<NewBillScreen> createState() => _NewBillState();
}

class _NewBillState extends ConsumerState<NewBillScreen> {
  KhataCustomer? _customer;
  bool _walkIn = false;
  bool _preselected = false;
  final _walkName = TextEditingController();
  final _discount = TextEditingController();
  final _paid = TextEditingController();
  final _note = TextEditingController();
  final List<BillItem> _items = [];
  String _mode = 'full'; // full | udhar | part
  DateTime _date = DateTime.now();
  bool _busy = false;

  @override
  void dispose() {
    _walkName.dispose();
    _discount.dispose();
    _paid.dispose();
    _note.dispose();
    super.dispose();
  }

  int get _subtotal => _items.fold(0, (s, i) => s + i.amountPaise);
  int get _discountPaise {
    final d = _paise(_discount.text);
    return d > _subtotal ? _subtotal : d;
  }

  int get _total => _subtotal - _discountPaise;
  int get _paidPaise {
    if (_walkIn || _mode == 'full') return _total;
    if (_mode == 'udhar') return 0;
    final p = _paise(_paid.text);
    return p > _total ? _total : p;
  }

  int get _udhar => _total - _paidPaise;

  Future<void> _pickCustomer() async {
    final choice = await showModalBottomSheet<_CustomerChoice>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _CustomerPicker(),
    );
    if (choice == null) return;
    setState(() {
      _walkIn = choice.walkIn;
      _customer = choice.customer;
      if (_walkIn) _mode = 'full';
    });
  }

  Future<void> _editItem(BillItem? initial, int? index) async {
    final r = await showDialog<BillItem>(
        context: context, builder: (_) => _ItemDialog(initial: initial));
    if (r == null) return;
    setState(() {
      if (index == null) {
        _items.add(r);
      } else {
        _items[index] = r;
      }
    });
  }

  Future<void> _addFromItems() async {
    final p = await showModalBottomSheet<Product>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _ProductPicker(),
    );
    if (p == null || !mounted) return;
    await _editItem(
        BillItem(name: p.name, unit: p.unit, qty: 1, ratePaise: p.pricePaise), null);
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (d != null) {
      final now = DateTime.now();
      setState(() => _date = DateTime(d.year, d.month, d.day, now.hour, now.minute));
    }
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    if (_customer == null && !_walkIn) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Choose a customer, or Walk-in customer.')));
      return;
    }
    if (_items.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('Add at least one item.')));
      return;
    }
    if (_mode == 'part' && !_walkIn && _paise(_paid.text) > _total) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Amount paid is more than the bill total.')));
      return;
    }
    setState(() => _busy = true);
    final router = GoRouter.of(context);
    try {
      final c = _customer;
      final id = await ref.read(billServiceProvider).createBill(
            customerId: c?.uid,
            customerName: c?.name ??
                (_walkName.text.trim().isEmpty ? 'Walk-in customer' : _walkName.text.trim()),
            customerPhone: c?.phone ?? '',
            items: List.of(_items),
            discountPaise: _discountPaise,
            paidPaise: _paidPaise,
            date: _date,
            note: _note.text.trim(),
          );
      router.pushReplacement('/retailer/bills/$id');
    } on StateError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      if (mounted) setState(() => _busy = false);
    } catch (_) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Could not save the bill. Please try again.')));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final customers = ref.watch(customersProvider);
    if (!_preselected && widget.customerId != null && customers.hasValue) {
      final m = customers.value!.where((c) => c.uid == widget.customerId);
      if (m.isNotEmpty) _customer = m.first;
      _preselected = true;
    }
    // Keep the balance shown up to date.
    final live = _customer == null
        ? null
        : customers.value?.where((c) => c.uid == _customer!.uid).firstOrNull ?? _customer;

    return Scaffold(
      appBar: AppBar(title: const Text('New bill')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        // Customer
        Card(
          child: ListTile(
            leading: const Icon(Icons.person),
            title: Text(_walkIn
                ? 'Walk-in customer'
                : (live?.name ?? 'Choose customer')),
            subtitle: live != null
                ? Text('Current balance: ${formatPaise(live.totalDuePaise)}')
                : (_walkIn ? const Text('Paid in full, no Khata') : null),
            trailing: const Icon(Icons.arrow_drop_down),
            onTap: _pickCustomer,
          ),
        ),
        if (_walkIn)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(
              controller: _walkName,
              decoration: const InputDecoration(
                  labelText: 'Name on invoice (optional)', border: OutlineInputBorder()),
            ),
          ),
        const SizedBox(height: 12),

        // Items
        Row(children: [
          Expanded(child: Text('Items', style: Theme.of(context).textTheme.titleMedium)),
          TextButton.icon(
              onPressed: _addFromItems,
              icon: const Icon(Icons.cookie_outlined),
              label: const Text('From items')),
          TextButton.icon(
              onPressed: () => _editItem(null, null),
              icon: const Icon(Icons.edit_note),
              label: const Text('Custom')),
        ]),
        if (_items.isEmpty)
          const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: Text('No items yet. Add sweets to this bill.'))),
        for (var i = 0; i < _items.length; i++)
          Card(
            child: ListTile(
              onTap: () => _editItem(_items[i], i),
              title: Text(_items[i].name),
              subtitle: Text(
                  '${fmtQty(_items[i].qty)} ${_items[i].unit} × ${formatPaise(_items[i].ratePaise)}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(formatPaise(_items[i].amountPaise),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _items.removeAt(i)),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 12),

        // Discount, date, note
        TextField(
          controller: _discount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
          decoration: const InputDecoration(
              labelText: 'Discount (optional)', prefixText: '₹ ', border: OutlineInputBorder()),
          onChanged: (_) => setState(() {}),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Bill date'),
          subtitle: Text(_dateFmt.format(_date)),
          trailing: const Icon(Icons.calendar_today),
          onTap: _pickDate,
        ),
        TextField(
          controller: _note,
          decoration: const InputDecoration(
              labelText: 'Note (optional)', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 16),

        // Payment
        if (!_walkIn) ...[
          Text('Payment', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'full', label: Text('Paid')),
              ButtonSegment(value: 'part', label: Text('Part')),
              ButtonSegment(value: 'udhar', label: Text('Udhar')),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          if (_mode == 'part') ...[
            const SizedBox(height: 8),
            TextField(
              controller: _paid,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
              decoration: const InputDecoration(
                  labelText: 'Amount received now',
                  prefixText: '₹ ',
                  border: OutlineInputBorder()),
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: 12),
        ],

        // Summary
        Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              _SumRow('Items total', formatPaise(_subtotal)),
              if (_discountPaise > 0) _SumRow('Discount', '− ${formatPaise(_discountPaise)}'),
              _SumRow('Bill total', formatPaise(_total), bold: true),
              _SumRow('Paid now', formatPaise(_paidPaise)),
              _SumRow('Added to Udhar', formatPaise(_udhar), bold: true),
              if (live != null)
                _SumRow('New balance', formatPaise(live.totalDuePaise + _udhar)),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Save bill'),
        ),
        const SizedBox(height: 24),
      ]),
    );
  }
}

class _SumRow extends StatelessWidget {
  const _SumRow(this.label, this.value, {this.bold = false});
  final String label, value;
  final bool bold;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label)),
          Text(value,
              style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
        ]),
      );
}

// ───────────────────────── Pickers & dialogs ─────────────────────────

class _CustomerPicker extends ConsumerStatefulWidget {
  const _CustomerPicker();
  @override
  ConsumerState<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends ConsumerState<_CustomerPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final customers = ref.watch(customersProvider);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search customer',
                  border: OutlineInputBorder(),
                  isDense: true),
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.directions_walk),
            title: const Text('Walk-in customer'),
            subtitle: const Text('Paid in full, no Khata'),
            onTap: () => Navigator.pop(context, _CustomerChoice.walkIn()),
          ),
          ListTile(
            leading: const Icon(Icons.person_add),
            title: const Text('New customer'),
            onTap: () async {
              final c = await showAddCustomerDialog(context, ref);
              if (c != null && context.mounted) {
                Navigator.pop(context, _CustomerChoice.customer(c));
              }
            },
          ),
          const Divider(height: 1),
          Expanded(
            child: customers.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('$e')),
              data: (list) {
                final shown = list
                    .where((c) => c.name.toLowerCase().contains(_q) || c.phone.contains(_q))
                    .toList();
                return ListView(children: [
                  for (final c in shown)
                    ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.person)),
                      title: Text(c.name),
                      subtitle: Text(c.phone),
                      trailing: c.totalDuePaise > 0
                          ? Text(formatPaise(c.totalDuePaise),
                              style: TextStyle(color: Colors.red.shade700))
                          : null,
                      onTap: () => Navigator.pop(context, _CustomerChoice.customer(c)),
                    ),
                ]);
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class _ProductPicker extends ConsumerStatefulWidget {
  const _ProductPicker();
  @override
  ConsumerState<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends ConsumerState<_ProductPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsProvider);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search sweets / items',
                  border: OutlineInputBorder(),
                  isDense: true),
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: products.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('$e')),
              data: (list) {
                final shown =
                    list.where((p) => p.name.toLowerCase().contains(_q)).toList();
                if (shown.isEmpty) {
                  return const Center(
                      child: Text('No items found. Add items in "Items & Prices",\nor use Custom.',
                          textAlign: TextAlign.center));
                }
                return ListView(children: [
                  for (final p in shown)
                    ListTile(
                      title: Text(p.name),
                      subtitle: Text('${formatPaise(p.pricePaise)} / ${p.unit}'),
                      onTap: () => Navigator.pop(context, p),
                    ),
                ]);
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class _ItemDialog extends StatefulWidget {
  const _ItemDialog({this.initial});
  final BillItem? initial;
  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  static const _baseUnits = ['kg', 'piece', 'box', 'dozen', 'packet', 'litre'];
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _rate = TextEditingController(
      text: widget.initial == null || widget.initial!.ratePaise == 0
          ? ''
          : (widget.initial!.ratePaise / 100).toStringAsFixed(2));
  late final _qty = TextEditingController(
      text: widget.initial == null ? '1' : fmtQty(widget.initial!.qty));
  late String _unit = widget.initial?.unit.isNotEmpty == true ? widget.initial!.unit : 'kg';
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _rate.dispose();
    _qty.dispose();
    super.dispose();
  }

  double get _q => double.tryParse(_qty.text) ?? 0;
  int get _r => _paise(_rate.text);
  int get _amount => (_r * _q).round();

  void _submit() {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Enter the item name');
      return;
    }
    if (_q <= 0 || _r <= 0) {
      setState(() => _error = 'Enter a rate and quantity');
      return;
    }
    Navigator.pop(
        context, BillItem(name: _name.text.trim(), unit: _unit, qty: _q, ratePaise: _r));
  }

  @override
  Widget build(BuildContext context) {
    final units = {..._baseUnits, _unit}.toList();
    return AlertDialog(
      title: Text(widget.initial == null ? 'Add item' : 'Edit item'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
                labelText: 'Item (e.g. Kaju Katli)',
                errorText: _error,
                border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _qty,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
                decoration: const InputDecoration(
                    labelText: 'Quantity', border: OutlineInputBorder()),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<String>(
                value: _unit,
                decoration:
                    const InputDecoration(labelText: 'Unit', border: OutlineInputBorder()),
                items: [for (final u in units) DropdownMenuItem(value: u, child: Text(u))],
                onChanged: (v) => setState(() => _unit = v ?? _unit),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: _rate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
            decoration: const InputDecoration(
                labelText: 'Rate per unit', prefixText: '₹ ', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Text('Amount: ${formatPaise(_amount)}',
              style: Theme.of(context).textTheme.titleMedium),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

// ───────────────────────── Bill details + invoice ─────────────────────────

class BillDetailScreen extends ConsumerWidget {
  const BillDetailScreen({super.key, required this.billId});
  final String billId;

  Future<void> _invoice(BuildContext context, WidgetRef ref, Bill b, {required bool print}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final shop = ref.read(shopProvider).value ?? const ShopInfo();
      if (print) {
        await printInvoicePdf(shop, b);
      } else {
        await shareInvoicePdf(shop, b);
      }
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not create the invoice.')));
    }
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref, Bill b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this bill?'),
        content: Text(b.udharPaise > 0 && !b.isWalkIn
            ? 'The ${formatPaise(b.udharPaise)} Udhar will be removed from ${b.customerName}\'s Khata.'
            : 'The bill will be marked as cancelled.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: const Text('Cancel bill')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(billServiceProvider).cancelBill(b.id);
      messenger.showSnackBar(const SnackBar(content: Text('Bill cancelled.')));
    } on StateError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not cancel. Try again.')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bills = ref.watch(billsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Bill')),
      body: bills.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (list) {
          final match = list.where((b) => b.id == billId);
          if (match.isEmpty) return const Center(child: Text('Bill not found.'));
          final b = match.first;
          return ListView(padding: const EdgeInsets.all(16), children: [
            Row(children: [
              Expanded(
                  child: Text('Bill #${billLabel(b.billNo)}',
                      style: Theme.of(context).textTheme.titleLarge)),
              if (b.cancelled)
                const Chip(label: Text('Cancelled'), backgroundColor: Color(0xFFFFE0E0)),
            ]),
            Text(_dateFmt.format(b.date)),
            const SizedBox(height: 4),
            Text(b.customerName.isEmpty ? 'Walk-in customer' : b.customerName,
                style: Theme.of(context).textTheme.titleMedium),
            if (b.customerPhone.isNotEmpty) Text(b.customerPhone),
            const Divider(height: 24),
            for (final i in b.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(
                      child: Text(
                          '${i.name}  (${fmtQty(i.qty)} ${i.unit} × ${formatPaise(i.ratePaise)})')),
                  Text(formatPaise(i.amountPaise)),
                ]),
              ),
            const Divider(height: 24),
            _SumRow('Items total', formatPaise(b.subtotalPaise)),
            if (b.discountPaise > 0) _SumRow('Discount', '− ${formatPaise(b.discountPaise)}'),
            _SumRow('Bill total', formatPaise(b.totalPaise), bold: true),
            _SumRow('Paid', formatPaise(b.paidPaise)),
            _SumRow('Udhar on this bill', formatPaise(b.udharPaise), bold: true),
            if (!b.isWalkIn) ...[
              const Divider(height: 24),
              _SumRow('Previous balance', formatPaise(b.prevDuePaise)),
              _SumRow('Balance after this bill', formatPaise(b.newDuePaise), bold: true),
            ],
            if (b.note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Note: ${b.note}'),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => _invoice(context, ref, b, print: false),
              icon: const Icon(Icons.share),
              label: const Text('Share invoice (PDF)'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _invoice(context, ref, b, print: true),
              icon: const Icon(Icons.print),
              label: const Text('Print / Save PDF'),
            ),
            if (!b.cancelled) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => _cancel(context, ref, b),
                child: Text('Cancel this bill',
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            ],
          ]);
        },
      ),
    );
  }
}

// ───────────────────────── Overall Hisab ─────────────────────────

class _ItemAgg {
  _ItemAgg(this.name, this.unit);
  final String name, unit;
  double qty = 0;
  int amount = 0;
}

class HisabScreen extends ConsumerStatefulWidget {
  const HisabScreen({super.key});
  @override
  ConsumerState<HisabScreen> createState() => _HisabState();
}

class _HisabState extends ConsumerState<HisabScreen> {
  int _range = 1; // 0 today, 1 this month, 2 all time

  bool _inRange(DateTime? d) {
    if (_range == 2) return true;
    if (d == null) return false;
    final n = DateTime.now();
    if (d.year != n.year || d.month != n.month) return false;
    return _range == 1 || d.day == n.day;
  }

  @override
  Widget build(BuildContext context) {
    final billsA = ref.watch(billsProvider);
    final repaysA = ref.watch(repaymentsProvider);
    final customersA = ref.watch(customersProvider);

    final loading = billsA.isLoading || customersA.isLoading;
    final bills = billsA.value ?? const <Bill>[];
    final repays = repaysA.value ?? const <Repayment>[];
    final customers = customersA.value ?? const <KhataCustomer>[];

    // Totals for the chosen period. A sale = an active (not cancelled) bill.
    var count = 0, sales = 0, discount = 0, paid = 0, udhar = 0, repaid = 0;
    final qtyByUnit = <String, double>{};
    final items = <String, _ItemAgg>{};

    void addItem(String name, String unit, double qty, int amount) {
      qtyByUnit[unit] = (qtyByUnit[unit] ?? 0) + qty;
      final a = items.putIfAbsent('$name|$unit', () => _ItemAgg(name, unit));
      a.qty += qty;
      a.amount += amount;
    }

    for (final b in bills.where((b) => !b.cancelled && _inRange(b.date))) {
      count++;
      sales += b.totalPaise;
      discount += b.discountPaise;
      paid += b.paidPaise;
      udhar += b.udharPaise;
      for (final i in b.items) {
        addItem(i.name, i.unit, i.qty, i.amountPaise);
      }
    }
    for (final r in repays.where((r) => _inRange(r.createdAt))) {
      repaid += r.amountPaise;
    }

    final outstanding = customers.fold<int>(0, (s, c) => s + c.totalDuePaise);
    final owing = customers.where((c) => c.totalDuePaise > 0).toList();
    final itemList = items.values.toList()..sort((a, b) => b.amount.compareTo(a.amount));

    Widget section(String title, List<Widget> children) => Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ]),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Hisab (Totals)')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('Today')),
                  ButtonSegment(value: 1, label: Text('This month')),
                  ButtonSegment(value: 2, label: Text('All time')),
                ],
                selected: {_range},
                onSelectionChanged: (s) => setState(() => _range = s.first),
              ),
              const SizedBox(height: 12),
              section('Sales', [
                _SumRow('Number of bills', '$count'),
                if (qtyByUnit.isEmpty)
                  const _SumRow('Total quantity', '—')
                else
                  _SumRow('Total quantity',
                      qtyByUnit.entries.map((e) => '${fmtQty(e.value)} ${e.key}').join(', ')),
                _SumRow('Discounts given', formatPaise(discount)),
                _SumRow('Total sales (price)', formatPaise(sales), bold: true),
              ]),
              const SizedBox(height: 8),
              section('Money', [
                _SumRow('Received at the time of sale', formatPaise(paid)),
                _SumRow('Given on Udhar', formatPaise(udhar)),
                _SumRow('Repayments received', formatPaise(repaid)),
                const Divider(),
                _SumRow('Total money received', formatPaise(paid + repaid), bold: true),
              ]),
              const SizedBox(height: 8),
              Card(
                color: outstanding > 0
                    ? Theme.of(context).colorScheme.errorContainer
                    : Theme.of(context).colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Total Udhar outstanding (all customers, now)'),
                    Text(formatPaise(outstanding),
                        style: Theme.of(context).textTheme.headlineSmall),
                    Text('${owing.length} customers owe money'),
                  ]),
                ),
              ),
              const SizedBox(height: 8),
              section('Who owes how much', [
                if (owing.isEmpty) const Text('Nobody owes anything.'),
                for (final c in owing)
                  InkWell(
                    onTap: () => context.push('/retailer/customers/${c.uid}'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Expanded(child: Text(c.name)),
                        Text(formatPaise(c.totalDuePaise),
                            style: TextStyle(
                                fontWeight: FontWeight.w600, color: Colors.red.shade700)),
                      ]),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              section('Item-wise sales (before discount)', [
                if (itemList.isEmpty) const Text('No sales in this period.'),
                for (final a in itemList)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Expanded(child: Text('${a.name}  (${fmtQty(a.qty)} ${a.unit})')),
                      Text(formatPaise(a.amount)),
                    ]),
                  ),
              ]),
              const SizedBox(height: 8),
              Text(
                'Sales count active bills. Cancelled bills are left out.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ]),
    );
  }
}
