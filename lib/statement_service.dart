// lib/statement_service.dart
// Builds a customer's Khata statement as text and opens WhatsApp or the SMS app
// with it pre-filled. The retailer reviews and taps Send in their own app, so no
// paid messaging service or backend is needed.

import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'khata.dart' show KhataEntry;
import 'product.dart' show formatPaise;

/// Plain-text statement: shop, recent transactions, and the balance due.
String buildStatement({
  required String shopName,
  required String customerName,
  required int duePaise,
  required List<KhataEntry> entries, // newest first
  int maxEntries = 10,
}) {
  final dateFmt = DateFormat('d MMM y');
  final b = StringBuffer()
    ..writeln('Namaste $customerName,')
    ..writeln('Khata statement from $shopName (${dateFmt.format(DateTime.now())})');

  final recent = entries.take(maxEntries).toList().reversed.toList(); // oldest → newest
  if (recent.isNotEmpty) {
    b
      ..writeln()
      ..writeln('Recent transactions:');
    for (final e in recent) {
      final day = e.createdAt == null ? '' : '${dateFmt.format(e.createdAt!)}: ';
      final sign = e.isDebit ? 'Udhar +' : 'Received -';
      b.writeln('$day${e.description}  ($sign${formatPaise(e.amountPaise)})');
    }
    if (entries.length > maxEntries) {
      b.writeln('(showing last $maxEntries of ${entries.length} entries)');
    }
  }

  b.writeln();
  if (duePaise > 0) {
    b
      ..writeln('Balance due: ${formatPaise(duePaise)}')
      ..write('Kindly pay at your earliest convenience. Thank you!');
  } else {
    b
      ..writeln('Balance due: ${formatPaise(0)}')
      ..write('Your account is settled. Thank you!');
  }
  return b.toString();
}

/// Digits only, with India's +91 added to plain 10-digit numbers.
String internationalPhone(String raw) {
  var d = raw.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('0')) d = d.substring(1);
  if (d.length == 10) d = '91$d';
  return d;
}

/// Opens WhatsApp with [message] ready to send. Returns false if it can't open.
Future<bool> openWhatsApp(String phone, String message) async {
  try {
    return await launchUrl(
      Uri.parse('https://wa.me/${internationalPhone(phone)}?text=${Uri.encodeComponent(message)}'),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {
    return false;
  }
}

/// Opens the phone's SMS app with [message] ready to send.
Future<bool> openSms(String phone, String message) async {
  try {
    return await launchUrl(
      Uri.parse('sms:${internationalPhone(phone)}?body=${Uri.encodeComponent(message)}'),
    );
  } catch (_) {
    return false;
  }
}
