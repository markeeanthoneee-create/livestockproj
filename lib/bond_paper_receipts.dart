// Additive bond-paper receipt layouts. No database or synchronization changes.
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:intl/intl.dart';
import 'main.dart' show Sale, PaymentLog, LocalDatabase;
import 'customer_receipts.dart';

enum BondPaperSize { a4, letter, legal }

class BondPaperReceipts {
  static PdfPageFormat _format(BondPaperSize size) {
    switch (size) {
      case BondPaperSize.a4: return PdfPageFormat.a4;
      case BondPaperSize.letter: return PdfPageFormat.letter;
      case BondPaperSize.legal: return PdfPageFormat.legal;
    }
  }

  static String _label(BondPaperSize size) {
    switch (size) {
      case BondPaperSize.a4: return 'A4';
      case BondPaperSize.letter: return 'Short Bond (Letter)';
      case BondPaperSize.legal: return 'Long Bond (Legal)';
    }
  }

  static String _cash(double value) => 'PHP ${NumberFormat('#,##0.00').format(value)}';
  static String _display(String value) => value.trim().isEmpty ? '-' : value;

  static pw.Widget _detail(String label, String value, {bool emphasized = false}) =>
      pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 5),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: 165, child: pw.Text(label, style: pw.TextStyle(fontWeight: emphasized ? pw.FontWeight.bold : pw.FontWeight.normal))),
          pw.Expanded(child: pw.Text(value, style: pw.TextStyle(fontWeight: emphasized ? pw.FontWeight.bold : pw.FontWeight.normal))),
        ]));

  static pw.Widget _header(String receiptType, BondPaperSize size) => pw.Column(children: [
    pw.Text('MEAT LIVESTOCK MANAGEMENT', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold)),
    pw.SizedBox(height: 5),
    pw.Text(receiptType, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
    pw.SizedBox(height: 3),
    pw.Text(_label(size), style: const pw.TextStyle(fontSize: 9)),
    pw.SizedBox(height: 20),
  ]);

  static Future<void> sale(Sale sale, BondPaperSize size) async {
    final logs = await LocalDatabase.instance.getPaymentLogs(sale.transactionUuid);
    final laterPayments = logs.fold<double>(0, (sum, payment) => sum + payment.amount);
    final initialPaid = (sale.amountPaid - laterPayments).clamp(0.0, sale.total).toDouble();
    final due = await CustomerReceipts.dueDate(sale.transactionUuid);
    final document = pw.Document();
    document.addPage(pw.MultiPage(pageFormat: _format(size),
      margin: const pw.EdgeInsets.fromLTRB(42, 44, 42, 44),
      build: (_) => [
        _header('SALES RECEIPT', size),
        _detail('Receipt number', 'SALE-${sale.transactionUuid}'),
        _detail('Transaction date', sale.createdAt),
        _detail('Customer', _display(sale.customerName)),
        _detail('Meat stall markings', _display(sale.meatStallMarkings)),
        pw.Divider(),
        _detail('Product', sale.product),
        _detail('Category', sale.category),
        _detail('Quantity / live weight', sale.quantity.toStringAsFixed(2)),
        _detail('Unit price', _cash(sale.price)),
        _detail('Total sale', _cash(sale.total), emphasized: true),
        _detail('Initial payment', _cash(initialPaid)),
        _detail('Balance after sale', _cash((sale.total - initialPaid).clamp(0.0, double.infinity).toDouble())),
        _detail('Payment due date', due ?? 'Not specified'),
        pw.Divider(),
        _detail('Current amount paid', _cash(sale.amountPaid)),
        _detail('Current balance', _cash(sale.consumerBalance), emphasized: true),
        pw.SizedBox(height: 32),
        pw.Text('Received by: ___________________________________'),
        pw.SizedBox(height: 16),
        pw.Text('Customer signature: ___________________________'),
        pw.SizedBox(height: 20),
        pw.Text('Initial payment is reconstructed from locally available collection logs.',
          style: const pw.TextStyle(fontSize: 9)),
      ]));
    await Printing.layoutPdf(
      name: 'sales_receipt_${sale.transactionUuid}_${size.name}.pdf',
      onLayout: (_) => document.save());
  }

  static Future<void> collection(PaymentLog payment, BondPaperSize size) async {
    final document = pw.Document();
    document.addPage(pw.MultiPage(pageFormat: _format(size),
      margin: const pw.EdgeInsets.fromLTRB(42, 44, 42, 44),
      build: (_) => [
        _header('COLLECTION RECEIPT', size),
        _detail('Receipt number', 'COL-${payment.paymentUuid}'),
        _detail('Transaction reference', payment.transactionUuid),
        _detail('Customer', _display(payment.customerName)),
        _detail('Payment date', payment.paidAt),
        _detail('Payment method', payment.method),
        pw.Divider(),
        _detail('Balance before payment', _cash(payment.balanceBefore)),
        _detail('Amount collected', _cash(payment.amount), emphasized: true),
        _detail('Remaining balance', _cash(payment.balanceAfter), emphasized: true),
        pw.SizedBox(height: 32),
        pw.Text('Collected by: __________________________________'),
        pw.SizedBox(height: 16),
        pw.Text('Customer signature: ___________________________'),
      ]));
    await Printing.layoutPdf(
      name: 'collection_receipt_${payment.paymentUuid}_${size.name}.pdf',
      onLayout: (_) => document.save());
  }
}
