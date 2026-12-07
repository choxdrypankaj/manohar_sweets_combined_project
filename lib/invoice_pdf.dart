// lib/invoice_pdf.dart
// PDF invoice for a bill and PDF account statement for a customer.
// Uses the `pdf` and `printing` packages. The ₹ sign needs a font that has it, so
// Noto Sans is fetched through `printing` (needs internet); if that fails the PDF
// falls back to the default font and writes "Rs." instead.

import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'billing.dart';
import 'khata.dart' show KhataEntry;
import 'product.dart' show formatPaise;
import 'shop_screens.dart' show ShopInfo;

final _day = DateFormat('d MMM y');

class _Fonts {
  _Fonts(this.theme, this.rupee);
  final pw.ThemeData? theme;
  final bool rupee;
  String money(int paise) =>
      rupee ? formatPaise(paise) : 'Rs. ${(paise / 100).toStringAsFixed(2)}';
}

Future<_Fonts> _fonts() async {
  try {
    final base = await PdfGoogleFonts.notoSansRegular();
    final bold = await PdfGoogleFonts.notoSansBold();
    return _Fonts(pw.ThemeData.withFont(base: base, bold: bold), true);
  } catch (_) {
    return _Fonts(null, false);
  }
}

pw.Widget _cell(String text,
        {bool bold = false, pw.TextAlign align = pw.TextAlign.left, PdfColor? color}) =>
    pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
      child: pw.Text(text,
          textAlign: align,
          style: pw.TextStyle(
              fontSize: 10,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: color)),
    );

pw.Widget _header(ShopInfo shop, String title, List<String> rightLines) => pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(shop.name,
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
          if (shop.address.isNotEmpty) pw.Text(shop.address, style: const pw.TextStyle(fontSize: 10)),
          if (shop.phone.isNotEmpty)
            pw.Text('Phone: ${shop.phone}', style: const pw.TextStyle(fontSize: 10)),
        ]),
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text(title, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
          for (final l in rightLines) pw.Text(l, style: const pw.TextStyle(fontSize: 10)),
        ]),
      ],
    );

pw.Widget _totalLine(String label, String value, {bool bold = false}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text(label,
            style: pw.TextStyle(
                fontSize: 11, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
        pw.Text(value,
            style: pw.TextStyle(
                fontSize: 11, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
      ]),
    );

pw.Widget _totalsBox(List<pw.Widget> lines) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.SizedBox(width: 240, child: pw.Column(children: lines)),
    );

// ───────────────────────── Invoice ─────────────────────────

Future<Uint8List> buildInvoicePdf(ShopInfo shop, Bill bill) async {
  final f = await _fonts();
  final doc = pw.Document(theme: f.theme, title: 'Invoice ${billLabel(bill.billNo)}');

  final rows = <pw.TableRow>[
    pw.TableRow(
      decoration: const pw.BoxDecoration(color: PdfColors.grey200),
      children: [
        _cell('#', bold: true),
        _cell('Item', bold: true),
        _cell('Qty', bold: true, align: pw.TextAlign.right),
        _cell('Rate', bold: true, align: pw.TextAlign.right),
        _cell('Amount', bold: true, align: pw.TextAlign.right),
      ],
    ),
    for (var i = 0; i < bill.items.length; i++)
      pw.TableRow(children: [
        _cell('${i + 1}'),
        _cell(bill.items[i].name),
        _cell('${fmtQty(bill.items[i].qty)} ${bill.items[i].unit}', align: pw.TextAlign.right),
        _cell(f.money(bill.items[i].ratePaise), align: pw.TextAlign.right),
        _cell(f.money(bill.items[i].amountPaise), align: pw.TextAlign.right),
      ]),
  ];

  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(32),
    build: (_) => [
      _header(shop, 'INVOICE', [
        'Invoice no: ${billLabel(bill.billNo)}',
        'Date: ${_day.format(bill.date)}',
        if (bill.cancelled) 'CANCELLED',
      ]),
      pw.SizedBox(height: 20),
      pw.Text('Bill to', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      pw.Text(bill.customerName.isEmpty ? 'Walk-in customer' : bill.customerName,
          style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      if (bill.customerPhone.isNotEmpty)
        pw.Text(bill.customerPhone, style: const pw.TextStyle(fontSize: 10)),
      pw.SizedBox(height: 14),
      pw.Table(
        border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
        columnWidths: {
          0: const pw.FixedColumnWidth(24),
          1: const pw.FlexColumnWidth(4),
          2: const pw.FlexColumnWidth(2),
          3: const pw.FlexColumnWidth(2),
          4: const pw.FlexColumnWidth(2),
        },
        children: rows,
      ),
      pw.SizedBox(height: 12),
      _totalsBox([
        _totalLine('Items total', f.money(bill.subtotalPaise)),
        if (bill.discountPaise > 0) _totalLine('Discount', '- ${f.money(bill.discountPaise)}'),
        _totalLine('Bill total', f.money(bill.totalPaise), bold: true),
        _totalLine('Paid', f.money(bill.paidPaise)),
        _totalLine('Balance on this bill (Udhar)', f.money(bill.udharPaise), bold: true),
        if (!bill.isWalkIn) ...[
          pw.Divider(color: PdfColors.grey500),
          _totalLine('Previous balance', f.money(bill.prevDuePaise)),
          _totalLine('Total outstanding', f.money(bill.newDuePaise), bold: true),
        ],
      ]),
      if (bill.note.isNotEmpty) ...[
        pw.SizedBox(height: 12),
        pw.Text('Note: ${bill.note}', style: const pw.TextStyle(fontSize: 10)),
      ],
      pw.SizedBox(height: 28),
      pw.Center(
          child: pw.Text('Thank you! Please visit again.',
              style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700))),
    ],
  ));
  return doc.save();
}

Future<void> shareInvoicePdf(ShopInfo shop, Bill bill) async {
  final bytes = await buildInvoicePdf(shop, bill);
  await Printing.sharePdf(bytes: bytes, filename: 'Invoice-${billLabel(bill.billNo)}.pdf');
}

Future<void> printInvoicePdf(ShopInfo shop, Bill bill) async {
  final bytes = await buildInvoicePdf(shop, bill);
  await Printing.layoutPdf(
      name: 'Invoice-${billLabel(bill.billNo)}', onLayout: (_) async => bytes);
}

// ───────────────────────── Customer statement ─────────────────────────

Future<Uint8List> buildStatementPdf({
  required ShopInfo shop,
  required String customerName,
  required String customerPhone,
  required List<Bill> bills, // active bills for this customer
  required List<KhataEntry> entries, // Khata ledger entries
  required int duePaise,
}) async {
  final f = await _fonts();
  final doc = pw.Document(theme: f.theme, title: 'Statement - $customerName');

  final sortedBills = [...bills]..sort((a, b) => a.date.compareTo(b.date));
  final ledger = [...entries]
    ..sort((a, b) =>
        (a.createdAt ?? DateTime.now()).compareTo(b.createdAt ?? DateTime.now()));

  final totalBilled = sortedBills.fold<int>(0, (s, b) => s + b.totalPaise);
  final paidAtSale = sortedBills.fold<int>(0, (s, b) => s + b.paidPaise);
  final udhar = sortedBills.fold<int>(0, (s, b) => s + b.udharPaise);
  final credits = ledger.where((e) => !e.isDebit).fold<int>(0, (s, e) => s + e.amountPaise);

  var running = 0;
  final ledgerRows = <pw.TableRow>[
    for (final e in ledger)
      () {
        running += e.isDebit ? e.amountPaise : -e.amountPaise;
        return pw.TableRow(children: [
          _cell(e.createdAt == null ? '' : _day.format(e.createdAt!)),
          _cell(e.description),
          _cell(e.isDebit ? f.money(e.amountPaise) : '', align: pw.TextAlign.right),
          _cell(e.isDebit ? '' : f.money(e.amountPaise), align: pw.TextAlign.right),
          _cell(f.money(running), align: pw.TextAlign.right),
        ]);
      }(),
  ];

  final headerRow = (List<String> labels, {List<int>? rightCols}) => pw.TableRow(
        decoration: const pw.BoxDecoration(color: PdfColors.grey200),
        children: [
          for (var i = 0; i < labels.length; i++)
            _cell(labels[i],
                bold: true,
                align: (rightCols ?? const []).contains(i)
                    ? pw.TextAlign.right
                    : pw.TextAlign.left),
        ],
      );

  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(32),
    build: (_) => [
      _header(shop, 'STATEMENT', ['Date: ${_day.format(DateTime.now())}']),
      pw.SizedBox(height: 18),
      pw.Text('Account of', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      pw.Text(customerName,
          style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      if (customerPhone.isNotEmpty)
        pw.Text(customerPhone, style: const pw.TextStyle(fontSize: 10)),
      pw.SizedBox(height: 12),
      _totalsBox([
        _totalLine('Total billed (${sortedBills.length} bills)', f.money(totalBilled)),
        _totalLine('Paid at the time of sale', f.money(paidAtSale)),
        _totalLine('Given on Udhar', f.money(udhar)),
        _totalLine('Repayments received', f.money(credits)),
        pw.Divider(color: PdfColors.grey500),
        _totalLine('Balance due now', f.money(duePaise), bold: true),
      ]),
      pw.SizedBox(height: 16),
      pw.Text('Bills', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 4),
      if (sortedBills.isEmpty)
        pw.Text('No bills.', style: const pw.TextStyle(fontSize: 10))
      else
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
          columnWidths: {
            0: const pw.FlexColumnWidth(2),
            1: const pw.FlexColumnWidth(1.5),
            2: const pw.FlexColumnWidth(2),
            3: const pw.FlexColumnWidth(2),
            4: const pw.FlexColumnWidth(2),
          },
          children: [
            headerRow(['Date', 'Bill no', 'Total', 'Paid', 'Udhar'], rightCols: [2, 3, 4]),
            for (final b in sortedBills)
              pw.TableRow(children: [
                _cell(_day.format(b.date)),
                _cell(billLabel(b.billNo)),
                _cell(f.money(b.totalPaise), align: pw.TextAlign.right),
                _cell(f.money(b.paidPaise), align: pw.TextAlign.right),
                _cell(f.money(b.udharPaise), align: pw.TextAlign.right),
              ]),
          ],
        ),
      pw.SizedBox(height: 16),
      pw.Text('Khata ledger',
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 4),
      if (ledgerRows.isEmpty)
        pw.Text('No entries.', style: const pw.TextStyle(fontSize: 10))
      else
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
          columnWidths: {
            0: const pw.FlexColumnWidth(2),
            1: const pw.FlexColumnWidth(4),
            2: const pw.FlexColumnWidth(2),
            3: const pw.FlexColumnWidth(2),
            4: const pw.FlexColumnWidth(2),
          },
          children: [
            headerRow(['Date', 'Details', 'Udhar', 'Received', 'Balance'],
                rightCols: [2, 3, 4]),
            ...ledgerRows,
          ],
        ),
    ],
  ));
  return doc.save();
}

Future<void> shareStatementPdf(Uint8List bytes, String customerName) {
  final safe = customerName.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
  return Printing.sharePdf(bytes: bytes, filename: 'Statement-$safe.pdf');
}
