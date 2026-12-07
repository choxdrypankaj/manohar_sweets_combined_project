// lib/khata.dart
// Customers, Khata (ledger) entries and recording repayments.
//
// ACCOUNTING RULES
//  • Money is integer paise.
//  • A repayment, its Khata credit and the customer's balance change are written
//    in ONE transaction, so they can never disagree.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'main.dart' show firestoreProvider, kShopId;
import 'product.dart' show formatPaise;

// ───────────────────────── Models ─────────────────────────

class KhataCustomer {
  KhataCustomer({
    required this.uid,
    required this.name,
    required this.phone,
    required this.totalDuePaise,
  });
  final String uid, name, phone; // uid = the customer's document id
  final int totalDuePaise;

  factory KhataCustomer.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    return KhataCustomer(
      uid: d.id,
      name: m['name'] ?? '',
      phone: m['phone'] ?? '',
      totalDuePaise: ((m['totalDue'] ?? 0) as num).toInt(),
    );
  }
}

class KhataEntry {
  KhataEntry({
    required this.id,
    required this.customerId,
    required this.orderId,
    required this.type,
    required this.amountPaise,
    required this.description,
    this.createdAt,
  });
  final String id, customerId, orderId, type, description; // type: debit | credit
  final int amountPaise;
  final DateTime? createdAt;
  bool get isDebit => type == 'debit';

  factory KhataEntry.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    return KhataEntry(
      id: d.id,
      customerId: m['customerId'] ?? '',
      orderId: m['orderId'] ?? '',
      type: m['type'] ?? 'debit',
      amountPaise: ((m['amountPaise'] ?? 0) as num).toInt(),
      description: m['description'] ?? '',
      createdAt: (m['createdAt'] as Timestamp?)?.toDate(),
    );
  }
}

// ───────────────────────── Service ─────────────────────────

class KhataService {
  KhataService(this._db);
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> get _shop =>
      _db.collection('shops').doc(kShopId);

  /// Record money received against a customer's Udhar balance.
  Future<void> recordRepayment({
    required String customerId,
    required int amountPaise,
    String note = '',
  }) =>
      _db.runTransaction((tx) async {
        if (amountPaise <= 0) throw StateError('Enter an amount greater than zero.');
        final custRef = _shop.collection('customers').doc(customerId);
        final snap = await tx.get(custRef);
        if (!snap.exists) throw StateError('Customer not found.');
        final due = ((snap.data()!['totalDue'] ?? 0) as num).toInt();
        if (amountPaise > due) {
          throw StateError('Amount is more than the outstanding ${formatPaise(due)}.');
        }
        tx.set(_shop.collection('khataEntries').doc(), {
          'customerId': customerId,
          'orderId': '',
          'kind': 'repayment',
          'type': 'credit',
          'amountPaise': amountPaise,
          'description': note.isEmpty ? 'Repayment received' : note,
          'createdAt': FieldValue.serverTimestamp(),
        });
        tx.update(custRef, {'totalDue': FieldValue.increment(-amountPaise)});
      });
}

// ───────────────────────── Providers ─────────────────────────

final khataServiceProvider =
    Provider((ref) => KhataService(ref.watch(firestoreProvider)));

CollectionReference<Map<String, dynamic>> _shopCol(Ref ref, String name) =>
    ref.watch(firestoreProvider).collection('shops').doc(kShopId).collection(name);

int _byNewest(DateTime? a, DateTime? b) =>
    (b ?? DateTime.now()).compareTo(a ?? DateTime.now());

/// All customers with balances (highest due first).
final customersProvider = StreamProvider<List<KhataCustomer>>((ref) {
  return _shopCol(ref, 'customers').snapshots().map((s) =>
      s.docs.map(KhataCustomer.fromDoc).toList()
        ..sort((a, b) => b.totalDuePaise.compareTo(a.totalDuePaise)));
});

/// Khata ledger entries for one customer (newest first).
final khataEntriesProvider =
    StreamProvider.family<List<KhataEntry>, String>((ref, customerId) {
  return _shopCol(ref, 'khataEntries')
      .where('customerId', isEqualTo: customerId)
      .snapshots()
      .map((s) => s.docs.map(KhataEntry.fromDoc).toList()
        ..sort((a, b) => _byNewest(a.createdAt, b.createdAt)));
});
