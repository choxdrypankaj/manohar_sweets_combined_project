// lib/billing.dart
// Shop-side billing ("notebook" entries): bills with decimal quantities
// (e.g. 0.5 kg), discount, amount paid now and the remaining Udhar.
//
// ACCOUNTING RULES (same as the rest of the app)
//  • Money is integer paise.
//  • A bill, its Udhar (Khata debit) and the customer's balance are written in ONE
//    transaction, so they can never disagree.
//  • Bills are never edited. A mistake is fixed by cancelling the bill, which writes
//    a reversing Khata credit (an audit trail, not a silent change).

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'main.dart' show firestoreProvider, kShopId;

/// 12.500 → "12.5", 2.000 → "2".
String fmtQty(double q) => q.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

String billLabel(int n) => n.toString().padLeft(4, '0');

// ───────────────────────── Models ─────────────────────────

class BillItem {
  const BillItem({
    required this.name,
    required this.unit,
    required this.qty,
    required this.ratePaise,
  });

  final String name, unit;
  final double qty; // decimal: 0.25 kg, 1.5 kg ...
  final int ratePaise; // price per one unit

  int get amountPaise => (ratePaise * qty).round();

  Map<String, dynamic> toMap() => {
        'name': name,
        'unit': unit,
        'qty': qty,
        'ratePaise': ratePaise,
        'amountPaise': amountPaise,
      };

  factory BillItem.fromMap(Map<String, dynamic> m) => BillItem(
        name: m['name'] ?? '',
        unit: m['unit'] ?? '',
        qty: ((m['qty'] ?? 0) as num).toDouble(),
        ratePaise: ((m['ratePaise'] ?? 0) as num).toInt(),
      );
}

class Bill {
  Bill({
    required this.id,
    required this.billNo,
    required this.customerId,
    required this.customerName,
    required this.customerPhone,
    required this.items,
    required this.subtotalPaise,
    required this.discountPaise,
    required this.totalPaise,
    required this.paidPaise,
    required this.udharPaise,
    required this.prevDuePaise,
    required this.newDuePaise,
    required this.note,
    required this.date,
    required this.cancelled,
  });

  final String id, customerId, customerName, customerPhone, note; // customerId '' = walk-in
  final int billNo;
  final List<BillItem> items;
  final int subtotalPaise, discountPaise, totalPaise, paidPaise, udharPaise;
  final int prevDuePaise, newDuePaise; // customer's balance before / after this bill
  final DateTime date;
  final bool cancelled;

  bool get isWalkIn => customerId.isEmpty;

  factory Bill.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    int i(String k) => ((m[k] ?? 0) as num).toInt();
    return Bill(
      id: d.id,
      billNo: i('billNo'),
      customerId: m['customerId'] ?? '',
      customerName: m['customerName'] ?? '',
      customerPhone: m['customerPhone'] ?? '',
      items: ((m['items'] ?? []) as List)
          .map((e) => BillItem.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList(),
      subtotalPaise: i('subtotalPaise'),
      discountPaise: i('discountPaise'),
      totalPaise: i('totalPaise'),
      paidPaise: i('paidPaise'),
      udharPaise: i('udharPaise'),
      prevDuePaise: i('prevDuePaise'),
      newDuePaise: i('newDuePaise'),
      note: m['note'] ?? '',
      date: (m['date'] as Timestamp?)?.toDate() ??
          (m['createdAt'] as Timestamp?)?.toDate() ??
          DateTime.now(),
      cancelled: m['status'] == 'cancelled',
    );
  }
}

/// A repayment received from a customer (Khata credit, excluding bill cancellations).
class Repayment {
  Repayment(this.amountPaise, this.createdAt);
  final int amountPaise;
  final DateTime? createdAt;
}

// ───────────────────────── Service ─────────────────────────

class BillService {
  BillService(this._db);
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> get _shop => _db.collection('shops').doc(kShopId);
  CollectionReference<Map<String, dynamic>> get _bills => _shop.collection('bills');

  /// Adds a customer who has no app account (a regular from the notebook).
  Future<String> createCustomer({required String name, String phone = ''}) async {
    final ref = await _shop.collection('customers').add({
      'uid': '',
      'name': name.trim(),
      'phone': phone.trim(),
      'totalDue': 0,
      'manual': true,
      'createdAt': FieldValue.serverTimestamp(),
    });
    return ref.id;
  }

  /// Creates a bill atomically. [customerId] null = walk-in (must be paid in full).
  /// Returns the new bill's document id.
  Future<String> createBill({
    String? customerId,
    required String customerName,
    String customerPhone = '',
    required List<BillItem> items,
    required int discountPaise,
    required int paidPaise,
    required DateTime date,
    String note = '',
  }) async {
    if (items.isEmpty) throw StateError('Add at least one item.');
    final subtotal = items.fold<int>(0, (s, i) => s + i.amountPaise);
    if (discountPaise < 0 || discountPaise > subtotal) {
      throw StateError('Discount cannot be more than the items total.');
    }
    final total = subtotal - discountPaise;
    if (paidPaise < 0 || paidPaise > total) {
      throw StateError('Amount paid must be between zero and the bill total.');
    }
    final udhar = total - paidPaise;
    if (customerId == null && udhar > 0) {
      throw StateError('A walk-in customer must pay in full. Choose a customer for Udhar.');
    }

    final billRef = _bills.doc();
    await _db.runTransaction((tx) async {
      // Reads first.
      final shopSnap = await tx.get(_shop);
      final billNo = ((shopSnap.data()?['billCounter'] ?? 0) as num).toInt() + 1;

      DocumentReference<Map<String, dynamic>>? custRef;
      var prevDue = 0;
      if (customerId != null) {
        custRef = _shop.collection('customers').doc(customerId);
        final cs = await tx.get(custRef);
        if (!cs.exists) throw StateError('Customer not found.');
        prevDue = ((cs.data()!['totalDue'] ?? 0) as num).toInt();
      }

      // Writes.
      tx.set(_shop, {'billCounter': billNo}, SetOptions(merge: true));
      tx.set(billRef, {
        'billNo': billNo,
        'customerId': customerId ?? '',
        'customerName': customerName,
        'customerPhone': customerPhone,
        'items': items.map((i) => i.toMap()).toList(),
        'subtotalPaise': subtotal,
        'discountPaise': discountPaise,
        'totalPaise': total,
        'paidPaise': paidPaise,
        'udharPaise': udhar,
        'prevDuePaise': prevDue,
        'newDuePaise': prevDue + udhar,
        'note': note,
        'status': 'active',
        'date': Timestamp.fromDate(date),
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (custRef != null && udhar > 0) {
        tx.set(_shop.collection('khataEntries').doc(), {
          'customerId': customerId,
          'orderId': '',
          'billId': billRef.id,
          'type': 'debit',
          'amountPaise': udhar,
          'description': 'Udhar for bill #${billLabel(billNo)}',
          'createdAt': FieldValue.serverTimestamp(),
        });
        tx.update(custRef, {'totalDue': FieldValue.increment(udhar)});
      }
    });
    return billRef.id;
  }

  /// Cancels a bill. Any Udhar it added is reversed with a Khata credit.
  Future<void> cancelBill(String billId) => _db.runTransaction((tx) async {
        final ref = _bills.doc(billId);
        final snap = await tx.get(ref);
        if (!snap.exists) throw StateError('Bill not found.');
        final b = Bill.fromDoc(snap);
        if (b.cancelled) throw StateError('This bill is already cancelled.');

        DocumentReference<Map<String, dynamic>>? custRef;
        if (!b.isWalkIn && b.udharPaise > 0) {
          custRef = _shop.collection('customers').doc(b.customerId);
          final cs = await tx.get(custRef);
          if (!cs.exists) throw StateError('Customer not found.');
        }

        tx.update(ref, {'status': 'cancelled', 'cancelledAt': FieldValue.serverTimestamp()});
        if (custRef != null) {
          tx.set(_shop.collection('khataEntries').doc(), {
            'customerId': b.customerId,
            'orderId': '',
            'billId': billId,
            'kind': 'bill_cancel',
            'type': 'credit',
            'amountPaise': b.udharPaise,
            'description': 'Bill #${billLabel(b.billNo)} cancelled',
            'createdAt': FieldValue.serverTimestamp(),
          });
          tx.update(custRef, {'totalDue': FieldValue.increment(-b.udharPaise)});
        }
      });
}

// ───────────────────────── Providers ─────────────────────────

final billServiceProvider = Provider((ref) => BillService(ref.watch(firestoreProvider)));

final billsProvider = StreamProvider<List<Bill>>((ref) {
  return ref
      .watch(firestoreProvider)
      .collection('shops')
      .doc(kShopId)
      .collection('bills')
      .snapshots()
      .map((s) => s.docs.map(Bill.fromDoc).toList()
        ..sort((a, b) {
          final c = b.date.compareTo(a.date);
          return c != 0 ? c : b.billNo.compareTo(a.billNo);
        }));
});

/// All repayments received (used by the overall Hisab).
final repaymentsProvider = StreamProvider<List<Repayment>>((ref) {
  return ref
      .watch(firestoreProvider)
      .collection('shops')
      .doc(kShopId)
      .collection('khataEntries')
      .where('type', isEqualTo: 'credit')
      .snapshots()
      .map((s) => s.docs
          .where((d) => d.data()['kind'] != 'bill_cancel')
          .map((d) => Repayment(
                ((d.data()['amountPaise'] ?? 0) as num).toInt(),
                (d.data()['createdAt'] as Timestamp?)?.toDate(),
              ))
          .toList());
});
