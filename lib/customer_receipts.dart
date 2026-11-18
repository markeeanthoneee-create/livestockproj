import 'thermal_receipts.dart';
// Additive receipt utility. Does not modify sales, payment, or sync records.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'main.dart' show Sale, PaymentLog, LocalDatabase;

class CustomerReceipts {
  static const _termsKey = 'livestock_receipt_due_dates_v1';
  static String _date(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
  static String _money(double n) => 'PHP ${NumberFormat('#,##0.00').format(n)}';

  // Receipt due dates are kept separately to avoid any migration or API change.
  static Future<void> saveDueDate(String transactionUuid, DateTime date) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_termsKey);
    final values = raw == null ? <String, dynamic>{} : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    values[transactionUuid] = _date(date);
    if (!await prefs.setString(_termsKey, jsonEncode(values))) {
      throw StateError('Could not store receipt due date locally.');
    }
  }

  static Future<String?> dueDate(String transactionUuid) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_termsKey);
    if (raw == null) return null;
    final values = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    return values[transactionUuid]?.toString();
  }

  static pw.Widget _line(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 4),
    child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.SizedBox(width: 155, child: pw.Text(label)),
      pw.Expanded(child: pw.Text(value)),
    ]),
  );

  static Future<void> salesReceipt(Sale sale) async {
    final logs = await LocalDatabase.instance.getPaymentLogs(sale.transactionUuid);
    final collected = logs.fold<double>(0, (sum, log) => sum + log.amount);
    final initialPaid = (sale.amountPaid - collected).clamp(0.0, sale.total).toDouble();
    final initialBalance = (sale.total - initialPaid).clamp(0.0, double.infinity).toDouble();
    final due = await dueDate(sale.transactionUuid);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.all(36), build: (_) => [
      pw.Center(child: pw.Text('MEAT LIVESTOCK MANAGEMENT', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold))),
      pw.Center(child: pw.Text('SALES RECEIPT', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold))),
      pw.SizedBox(height: 20),
      _line('Receipt number', 'SALE-${sale.transactionUuid}'),
      _line('Transaction date', sale.createdAt),
      _line('Customer', sale.customerName),
      _line('Meat stall markings', sale.meatStallMarkings.isEmpty ? '-' : sale.meatStallMarkings),
      pw.Divider(),
      _line('Product', sale.product),
      _line('Category', sale.category),
      _line('Quantity / live weight', '${sale.quantity.toStringAsFixed(2)} kg'),
      _line('Unit price', _money(sale.price)),
      _line('Sale total', _money(sale.total)),
      _line('Initial payment', _money(initialPaid)),
      _line('Balance after sale', _money(initialBalance)),
      _line('Payment due date', due ?? 'Not specified'),
      pw.Divider(),
      _line('Current amount paid', _money(sale.amountPaid)),
      _line('Current outstanding balance', _money(sale.consumerBalance)),
      pw.SizedBox(height: 35),
      pw.Text('Received by: ______________________________'),
      pw.SizedBox(height: 14),
      pw.Text('Customer signature: _______________________'),
      pw.SizedBox(height: 20),
      pw.Text('Note: Initial payment is reconstructed from locally available collection logs.', style: const pw.TextStyle(fontSize: 9)),
    ]));
    await Printing.layoutPdf(onLayout: (_) async => doc.save(), name: 'sales_receipt_${sale.transactionUuid}.pdf');
  }

  static Future<void> collectionReceipt(PaymentLog payment) async {
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.all(36), build: (_) => [
      pw.Center(child: pw.Text('MEAT LIVESTOCK MANAGEMENT', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold))),
      pw.Center(child: pw.Text('COLLECTION RECEIPT', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold))),
      pw.SizedBox(height: 20),
      _line('Receipt number', 'COL-${payment.paymentUuid}'),
      _line('Transaction reference', payment.transactionUuid),
      _line('Customer', payment.customerName),
      _line('Payment date', payment.paidAt),
      _line('Payment method', payment.method),
      pw.Divider(),
      _line('Balance before payment', _money(payment.balanceBefore)),
      _line('Amount collected', _money(payment.amount)),
      _line('Remaining balance', _money(payment.balanceAfter)),
      pw.SizedBox(height: 35),
      pw.Text('Collected by: ______________________________'),
      pw.SizedBox(height: 14),
      pw.Text('Customer signature: _______________________'),
    ]));
    await Printing.layoutPdf(onLayout: (_) async => doc.save(), name: 'collection_receipt_${payment.paymentUuid}.pdf');
  }

  static Future<void> offerCollectionReceipt(BuildContext context, PaymentLog payment) async {
    if (!context.mounted) return;
    final print = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Collection receipt'),
      content: const Text('Payment saved. Print or save the collection receipt now?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Print / Save')),
      ],
    ));
    if (print == true && context.mounted) await ThermalReceipts.chooseCollection(context, payment);
  }
}
