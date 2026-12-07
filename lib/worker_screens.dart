// lib/worker_screens.dart
// Retailer-only: manage workers and keep a ledger of money given to / received
// from each worker (salary, advances, collections, etc.).
//
//   "You gave" = money the shop paid to the worker (salary, advance, bonus...)
//   "You got"  = money the worker handed to the shop (collection, advance returned...)

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'main.dart' show firestoreProvider, kShopId;
import 'product.dart';

final _dateFmt = DateFormat('d MMM y');
final _monthFmt = DateFormat('MMMM y');

const Map<String, String> kGaveCategories = {
  'salary': 'Salary',
  'advance': 'Advance',
  'bonus': 'Bonus',
  'expense': 'Expense paid',
  'other': 'Other',
};

const Map<String, String> kGotCategories = {
  'collection': 'Cash collection',
  'advance_return': 'Advance returned',
  'other': 'Other',
};

// ───────────────────────── Models ─────────────────────────

class Worker {
  Worker({
    this.id = '',
    required this.name,
    this.phone = '',
    this.role = '',
    this.salaryPaise = 0,
    this.notes = '',
    this.active = true,
    required this.joinedAt,
  });

  final String id, name, phone, role, notes;
  final int salaryPaise; // monthly salary, integer paise
  final bool active;
  final DateTime joinedAt;

  factory Worker.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    return Worker(
      id: d.id,
      name: m['name'] ?? '',
      phone: m['phone'] ?? '',
      role: m['role'] ?? '',
      salaryPaise: (m['salaryPaise'] ?? 0) as int,
      notes: m['notes'] ?? '',
      active: m['active'] ?? true,
      joinedAt: (m['joinedAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'nameLower': name.toLowerCase(),
        'phone': phone,
        'role': role,
        'salaryPaise': salaryPaise,
        'notes': notes,
        'active': active,
        'joinedAt': Timestamp.fromDate(joinedAt),
      };
}

class WorkerEntry {
  WorkerEntry({
    required this.id,
    required this.workerId,
    required this.type,
    required this.category,
    required this.amountPaise,
    required this.note,
    required this.date,
  });

  final String id, workerId, type, category, note; // type: gave | got
  final int amountPaise;
  final DateTime date;

  bool get gave => type == 'gave';
  String get categoryLabel =>
      (gave ? kGaveCategories : kGotCategories)[category] ?? category;

  factory WorkerEntry.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    return WorkerEntry(
      id: d.id,
      workerId: m['workerId'] ?? '',
      type: m['type'] ?? 'gave',
      category: m['category'] ?? 'other',
      amountPaise: (m['amountPaise'] ?? 0) as int,
      note: m['note'] ?? '',
      date: (m['date'] as Timestamp?)?.toDate() ??
          (m['createdAt'] as Timestamp?)?.toDate() ??
          DateTime.now(),
    );
  }
}

class WorkerStats {
  int gave = 0, got = 0, monthGave = 0, monthGot = 0, monthSalary = 0;
  int get net => gave - got; // positive = shop has paid out more than it received
}

WorkerStats _stats(Iterable<WorkerEntry> entries) {
  final now = DateTime.now();
  final s = WorkerStats();
  for (final e in entries) {
    final thisMonth = e.date.year == now.year && e.date.month == now.month;
    if (e.gave) {
      s.gave += e.amountPaise;
      if (thisMonth) {
        s.monthGave += e.amountPaise;
        if (e.category == 'salary') s.monthSalary += e.amountPaise;
      }
    } else {
      s.got += e.amountPaise;
      if (thisMonth) s.monthGot += e.amountPaise;
    }
  }
  return s;
}

// ───────────────────────── Service & providers ─────────────────────────

class WorkerService {
  WorkerService(this._db);
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> get _shop => _db.collection('shops').doc(kShopId);
  CollectionReference<Map<String, dynamic>> get _workers => _shop.collection('workers');
  CollectionReference<Map<String, dynamic>> get _entries => _shop.collection('workerEntries');

  Future<void> saveWorker(Worker w) async {
    if (w.id.isEmpty) {
      await _workers.add({...w.toMap(), 'createdAt': FieldValue.serverTimestamp()});
    } else {
      await _workers.doc(w.id).update({...w.toMap(), 'updatedAt': FieldValue.serverTimestamp()});
    }
  }

  Future<void> addEntry({
    required String workerId,
    required String type,
    required String category,
    required int amountPaise,
    required DateTime date,
    String note = '',
  }) {
    if (amountPaise <= 0) throw StateError('Enter an amount greater than zero.');
    return _entries.add({
      'workerId': workerId,
      'type': type,
      'category': category,
      'amountPaise': amountPaise,
      'note': note,
      'date': Timestamp.fromDate(date),
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> deleteEntry(String id) => _entries.doc(id).delete();
}

final workerServiceProvider =
    Provider((ref) => WorkerService(ref.watch(firestoreProvider)));

final workersProvider = StreamProvider<List<Worker>>((ref) {
  return ref
      .watch(firestoreProvider)
      .collection('shops')
      .doc(kShopId)
      .collection('workers')
      .snapshots()
      .map((s) => s.docs.map(Worker.fromDoc).toList()
        ..sort((a, b) {
          if (a.active != b.active) return a.active ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        }));
});

/// Every worker ledger entry in the shop (newest first). Filtered per worker on screen.
final workerEntriesProvider = StreamProvider<List<WorkerEntry>>((ref) {
  return ref
      .watch(firestoreProvider)
      .collection('shops')
      .doc(kShopId)
      .collection('workerEntries')
      .snapshots()
      .map((s) => s.docs.map(WorkerEntry.fromDoc).toList()
        ..sort((a, b) => b.date.compareTo(a.date)));
});

// ───────────────────────── Workers list ─────────────────────────

class WorkersScreen extends ConsumerWidget {
  const WorkersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workers = ref.watch(workersProvider);
    final entries = ref.watch(workerEntriesProvider).value ?? const <WorkerEntry>[];

    return Scaffold(
      appBar: AppBar(title: const Text('Workers')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/retailer/workers/new'),
        icon: const Icon(Icons.person_add),
        label: const Text('Add worker'),
      ),
      body: workers.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not load workers.\n$e')),
        data: (list) {
          final all = _stats(entries);
          return ListView(padding: const EdgeInsets.only(bottom: 88), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('This month (${_monthFmt.format(DateTime.now())})'),
                    const SizedBox(height: 6),
                    Text('Paid to workers: ${formatPaise(all.monthGave)}',
                        style: Theme.of(context).textTheme.titleMedium),
                    Text('Received from workers: ${formatPaise(all.monthGot)}'),
                    Text('${list.where((w) => w.active).length} active workers'),
                  ]),
                ),
              ),
            ),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('No workers yet. Tap "Add worker".')),
              ),
            for (final w in list)
              Builder(builder: (_) {
                final s = _stats(entries.where((e) => e.workerId == w.id));
                return ListTile(
                  onTap: () => context.push('/retailer/workers/${w.id}'),
                  leading: CircleAvatar(
                    child: Text(w.name.isEmpty ? '?' : w.name[0].toUpperCase()),
                  ),
                  title: Text(w.active ? w.name : '${w.name} (inactive)'),
                  subtitle: Text([
                    if (w.role.isNotEmpty) w.role,
                    'This month: ${formatPaise(s.monthGave)}',
                  ].join('  •  ')),
                  trailing: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(formatPaise(s.net), style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text('net paid', style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                );
              }),
          ]);
        },
      ),
    );
  }
}

// ───────────────────────── Add / edit worker ─────────────────────────

class WorkerFormScreen extends ConsumerStatefulWidget {
  const WorkerFormScreen({super.key, this.workerId});
  final String? workerId; // null = new worker
  @override
  ConsumerState<WorkerFormScreen> createState() => _WorkerFormState();
}

class _WorkerFormState extends ConsumerState<WorkerFormScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _role = TextEditingController();
  final _salary = TextEditingController();
  final _notes = TextEditingController();
  DateTime _joined = DateTime.now();
  bool _active = true;
  bool _busy = false;
  bool _loaded = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _role, _salary, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  void _prefill(Worker w) {
    _name.text = w.name;
    _phone.text = w.phone;
    _role.text = w.role;
    _salary.text = w.salaryPaise == 0 ? '' : (w.salaryPaise / 100).toStringAsFixed(2);
    _notes.text = w.notes;
    _joined = w.joinedAt;
    _active = w.active;
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _joined,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (d != null) setState(() => _joined = d);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final salary = double.tryParse(_salary.text) ?? 0;
      await ref.read(workerServiceProvider).saveWorker(Worker(
            id: widget.workerId ?? '',
            name: _name.text.trim(),
            phone: _phone.text.trim(),
            role: _role.text.trim(),
            salaryPaise: (salary * 100).round(),
            notes: _notes.text.trim(),
            active: _active,
            joinedAt: _joined,
          ));
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $e')));
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.workerId != null;
    if (editing && !_loaded) {
      return ref.watch(workersProvider).when(
            loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
            error: (e, _) => Scaffold(body: Center(child: Text('$e'))),
            data: (list) {
              final match = list.where((w) => w.id == widget.workerId);
              if (match.isEmpty) {
                return const Scaffold(body: Center(child: Text('Worker not found.')));
              }
              _prefill(match.first);
              _loaded = true;
              return _buildForm(editing);
            },
          );
    }
    return _buildForm(editing);
  }

  Widget _buildForm(bool editing) => Scaffold(
        appBar: AppBar(title: Text(editing ? 'Edit worker' : 'Add worker')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: _form,
            child: Column(children: [
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                    labelText: 'Worker name', border: OutlineInputBorder()),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                    labelText: 'Phone (optional)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _role,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                    labelText: 'Role (e.g. Helper, Delivery)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _salary,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
                decoration: const InputDecoration(
                    labelText: 'Monthly salary (optional)',
                    prefixText: '₹ ',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 14),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Joining date'),
                subtitle: Text(_dateFmt.format(_joined)),
                trailing: const Icon(Icons.calendar_today),
                onTap: _pickDate,
              ),
              TextFormField(
                controller: _notes,
                maxLines: 3,
                decoration: const InputDecoration(
                    labelText: 'Notes (address, ID, etc.)', border: OutlineInputBorder()),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Currently working'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _save,
                  child: _busy
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(editing ? 'Save changes' : 'Add worker'),
                ),
              ),
            ]),
          ),
        ),
      );
}

// ───────────────────────── Worker detail & ledger ─────────────────────────

class WorkerDetailScreen extends ConsumerWidget {
  const WorkerDetailScreen({super.key, required this.workerId});
  final String workerId;

  Future<void> _addEntry(BuildContext context, WidgetRef ref, Worker w, bool gave) async {
    final input = await showDialog<_EntryInput>(
      context: context,
      builder: (_) => _EntryDialog(gave: gave, workerName: w.name),
    );
    if (input == null || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(workerServiceProvider).addEntry(
            workerId: w.id,
            type: gave ? 'gave' : 'got',
            category: input.category,
            amountPaise: input.amountPaise,
            date: input.date,
            note: input.note,
          );
      messenger.showSnackBar(SnackBar(
          content: Text('${gave ? 'Gave' : 'Got'} ${formatPaise(input.amountPaise)} recorded.')));
    } on StateError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not save. Try again.')));
    }
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref, WorkerEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this entry?'),
        content: Text(
            '${e.gave ? 'Gave' : 'Got'} ${formatPaise(e.amountPaise)} (${e.categoryLabel}) on ${_dateFmt.format(e.date)} will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await ref.read(workerServiceProvider).deleteEntry(e.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workers = ref.watch(workersProvider);
    final allEntries = ref.watch(workerEntriesProvider);

    return workers.when(
      loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(body: Center(child: Text('$e'))),
      data: (list) {
        final match = list.where((w) => w.id == workerId);
        if (match.isEmpty) {
          return Scaffold(
              appBar: AppBar(), body: const Center(child: Text('Worker not found.')));
        }
        final w = match.first;
        final entries = (allEntries.value ?? const <WorkerEntry>[])
            .where((e) => e.workerId == w.id)
            .toList();
        final s = _stats(entries);
        final salaryDue = w.salaryPaise > s.monthSalary ? w.salaryPaise - s.monthSalary : 0;

        Widget row(String label, String value, {bool bold = false}) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Expanded(child: Text(label)),
                Text(value,
                    style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
              ]),
            );

        return Scaffold(
          appBar: AppBar(
            title: Text(w.name),
            actions: [
              IconButton(
                tooltip: 'Edit worker',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => context.push('/retailer/workers/${w.id}/edit'),
              ),
            ],
          ),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            Card(
              child: ListTile(
                leading: CircleAvatar(
                    child: Text(w.name.isEmpty ? '?' : w.name[0].toUpperCase())),
                title: Text(w.role.isEmpty ? 'Worker' : w.role),
                subtitle: Text([
                  if (w.phone.isNotEmpty) w.phone,
                  'Joined ${_dateFmt.format(w.joinedAt)}',
                  if (w.salaryPaise > 0) 'Salary ${formatPaise(w.salaryPaise)}/month',
                  if (!w.active) 'Inactive',
                  if (w.notes.isNotEmpty) w.notes,
                ].join('\n')),
                isThreeLine: true,
              ),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_monthFmt.format(DateTime.now()),
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 6),
                  row('You gave', formatPaise(s.monthGave)),
                  row('You got', formatPaise(s.monthGot)),
                  if (w.salaryPaise > 0)
                    row('Salary still due this month', formatPaise(salaryDue), bold: true),
                  const Divider(height: 24),
                  Text('All time', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 6),
                  row('Total given to worker', formatPaise(s.gave)),
                  row('Total received from worker', formatPaise(s.got)),
                  row('Net paid out', formatPaise(s.net), bold: true),
                ]),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
                  onPressed: () => _addEntry(context, ref, w, true),
                  icon: const Icon(Icons.arrow_upward),
                  label: const Text('You gave'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.green.shade700),
                  onPressed: () => _addEntry(context, ref, w, false),
                  icon: const Icon(Icons.arrow_downward),
                  label: const Text('You got'),
                ),
              ),
            ]),
            const SizedBox(height: 16),
            Text('Transactions', style: Theme.of(context).textTheme.titleMedium),
            if (entries.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('No transactions yet.')),
              ),
            for (final e in entries)
              ListTile(
                onLongPress: () => _confirmDelete(context, ref, e),
                leading: CircleAvatar(
                  backgroundColor: (e.gave ? Colors.red : Colors.green).withValues(alpha: 0.12),
                  child: Icon(e.gave ? Icons.arrow_upward : Icons.arrow_downward,
                      size: 20, color: e.gave ? Colors.red.shade700 : Colors.green.shade700),
                ),
                title: Text(e.note.isEmpty ? e.categoryLabel : '${e.categoryLabel} — ${e.note}'),
                subtitle: Text(_dateFmt.format(e.date)),
                trailing: Text(
                  '${e.gave ? '−' : '+'}${formatPaise(e.amountPaise)}',
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: e.gave ? Colors.red.shade700 : Colors.green.shade700),
                ),
              ),
            if (entries.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Long-press an entry to delete it.',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
          ]),
        );
      },
    );
  }
}

// ───────────────────────── Entry dialog ─────────────────────────

class _EntryInput {
  _EntryInput(this.amountPaise, this.category, this.date, this.note);
  final int amountPaise;
  final String category, note;
  final DateTime date;
}

class _EntryDialog extends StatefulWidget {
  const _EntryDialog({required this.gave, required this.workerName});
  final bool gave;
  final String workerName;
  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  late String _category = widget.gave ? 'salary' : 'collection';
  DateTime _date = DateTime.now();
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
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

  void _submit() {
    final v = double.tryParse(_amount.text);
    if (v == null || v <= 0) {
      setState(() => _error = 'Enter an amount');
      return;
    }
    Navigator.pop(
        context, _EntryInput((v * 100).round(), _category, _date, _note.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final categories = widget.gave ? kGaveCategories : kGotCategories;
    return AlertDialog(
      title: Text(widget.gave ? 'You gave ${widget.workerName}' : 'You got from ${widget.workerName}'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
            decoration: InputDecoration(
                labelText: 'Amount',
                prefixText: '₹ ',
                errorText: _error,
                border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _category,
            decoration: const InputDecoration(labelText: 'Type', border: OutlineInputBorder()),
            items: [
              for (final e in categories.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Date'),
            subtitle: Text(_dateFmt.format(_date)),
            trailing: const Icon(Icons.calendar_today),
            onTap: _pickDate,
          ),
          TextField(
            controller: _note,
            decoration: const InputDecoration(
                labelText: 'Note (optional)', border: OutlineInputBorder()),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}
