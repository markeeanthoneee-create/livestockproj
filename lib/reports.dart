import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'main.dart' show LocalDatabase, Sale, PaymentLog;

/// Read-only reporting. Never writes sales, payments, or sync flags.
class LivestockReportsPage extends StatefulWidget {
  const LivestockReportsPage({super.key});
  @override
  State<LivestockReportsPage> createState() => _LivestockReportsPageState();
}

class _CollectionEntry {
  final String customer, reference, date, source;
  final double amount;
  const _CollectionEntry(this.customer, this.reference, this.date, this.amount, this.source);
}

class _LivestockReportsPageState extends State<LivestockReportsPage> {
  final _money = NumberFormat.currency(locale: 'en_PH', symbol: '₱');
  final _date = DateFormat('yyyy-MM-dd');
  List<Sale> _sales = [];
  List<_CollectionEntry> _collections = [];
  bool _loading = true;
  String? _error;
  String _kind = 'Sales';
  String _period = 'Daily';
  DateTime _selected = DateTime.now();
  DateTime? _customStart, _customEnd;
  String _customer = 'All customers';
  String _meatType = 'All meat types';
  String _paperSize = 'Letter (Bond)';

  bool get _thermalPaper => _paperSize == '58mm Thermal';

  PdfPageFormat get _selectedPageFormat {
    switch (_paperSize) {
      case 'A4': return PdfPageFormat.a4;
      case 'Legal (Bond)': return const PdfPageFormat(612, 1008);
      case '58mm Thermal': return PdfPageFormat(58 * PdfPageFormat.mm, 297 * PdfPageFormat.mm);
      default: return PdfPageFormat.letter;
    }
  }


  @override
  void initState() {
    super.initState();
    _load();
  }

  DateTime? _parseDate(String raw) {
    if (raw.length < 10) return null;
    return DateTime.tryParse(raw.substring(0, 10));
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final sales = await LocalDatabase.instance.getSales();
      final entries = <_CollectionEntry>[];
      for (final sale in sales) {
        final logs = await LocalDatabase.instance.getPaymentLogs(sale.transactionUuid);
        final loggedTotal = logs.fold<double>(0, (sum, log) => sum + log.amount);
        // Current amountPaid includes subsequent payments. The residual is
        // the initial payment; its date is inferred from the sale date.
        final initial = sale.amountPaid - loggedTotal;
        if (initial > 0.005) {
          entries.add(_CollectionEntry(sale.customerName, sale.transactionUuid,
              sale.createdAt, initial, 'Initial sale payment (date inferred)'));
        }
        for (final PaymentLog log in logs) {
          entries.add(_CollectionEntry(sale.customerName, sale.transactionUuid,
              log.paidAt, log.amount, log.method));
        }
      }
      if (!mounted) return;
      setState(() { _sales = sales; _collections = entries; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  DateTime get _from {
    final d = DateTime(_selected.year, _selected.month, _selected.day);
    switch (_period) {
      case 'Weekly': return d.subtract(Duration(days: d.weekday - 1));
      case 'Monthly': return DateTime(d.year, d.month);
      case 'Custom': return _customStart ?? d;
      default: return d;
    }
  }
  DateTime get _toExclusive {
    switch (_period) {
      case 'Weekly': return _from.add(const Duration(days: 7));
      case 'Monthly': return DateTime(_selected.year, _selected.month + 1);
      case 'Custom': return (_customEnd ?? _from).add(const Duration(days: 1));
      default: return _from.add(const Duration(days: 1));
    }
  }
  bool _inRange(String value) {
    final date = _parseDate(value);
    return date != null && !date.isBefore(_from) && date.isBefore(_toExclusive);
  }
  bool _matchesCustomer(String name) => _customer == 'All customers' ||
      name.trim().toLowerCase() == _customer.trim().toLowerCase();

  String _meatTypeOf(String product) {
    final value = product.trim().toLowerCase();
    if (value.contains('pork') || value.contains('pig') || value.contains('swine') || value.contains('hog')) return 'Pork';
    if (value.contains('beef') || value.contains('cow') || value.contains('cattle')) return 'Beef';
    if (value.contains('chicken') || value.contains('poultry')) return 'Chicken';
    return 'Other Products';
  }

  bool _matchesMeat(Sale sale) => _meatType == 'All meat types' ||
      _meatTypeOf(sale.product) == _meatType;
  bool _matchesCollectionMeat(_CollectionEntry entry) => _meatType == 'All meat types' ||
      _sales.any((sale) => sale.transactionUuid == entry.reference && _matchesMeat(sale));
  List<Sale> get _filteredSales => _sales.where((s) =>
      _inRange(s.createdAt) && _matchesCustomer(s.customerName) && _matchesMeat(s)).toList();
  List<_CollectionEntry> get _filteredCollections => _collections.where((c) =>
      _inRange(c.date) && _matchesCustomer(c.customer) && _matchesCollectionMeat(c)).toList();
  List<Sale> get _balanceSales => _sales.where((s) => _matchesCustomer(s.customerName) && _matchesMeat(s)).toList();
  double get _salesTotal => _filteredSales.fold(0, (double a, s) => a + s.total);
  double get _collectionsTotal => _filteredCollections.fold(0, (double a, c) => a + c.amount);
  double get _balanceTotal => _balanceSales.fold(0, (double a, s) => a + s.consumerBalance);
  String get _rangeLabel => '${_date.format(_from)} to ${_date.format(_toExclusive.subtract(const Duration(days: 1)))}';

  // Read-only transaction-level view. Preserve recorded balances rather than
  // silently replacing them with computed values.
  List<List<String>> _transactionRows() {
    final sales = _filteredSales.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final rows = <List<String>>[
      ['Sale date', 'Customer', 'Meat', 'Stall markings', 'Reference',
       'Qty (kg/head)', 'Unit price', 'Sales', 'Paid', 'Balance', 'Status'],
    ];
    for (final s in sales) {
      final expected = s.total - s.amountPaid;
      final mismatch = (expected - s.consumerBalance).abs() > 0.01;
      final status = mismatch ? 'CHECK BALANCE'
          : s.consumerBalance <= 0.005 ? 'Paid'
          : s.amountPaid <= 0.005 ? 'Unpaid' : 'Partial';
      rows.add([s.createdAt, s.customerName, s.product,
        s.meatStallMarkings, s.transactionUuid,
        s.quantity.toStringAsFixed(2), s.price.toStringAsFixed(2),
        s.total.toStringAsFixed(2), s.amountPaid.toStringAsFixed(2),
        s.consumerBalance.toStringAsFixed(2), status]);
    }
    rows.add(['TOTAL', '${sales.length} transactions', '', '', '', '', '',
      sales.fold<double>(0, (a, s) => a + s.total).toStringAsFixed(2),
      sales.fold<double>(0, (a, s) => a + s.amountPaid).toStringAsFixed(2),
      sales.fold<double>(0, (a, s) => a + s.consumerBalance).toStringAsFixed(2), '']);
    return rows;
  }

  // Compact on-screen view only. The full transaction columns remain in
  // _transactionRows() for CSV and PDF exports.
  String _paymentStatus(Sale sale) {
    if (((sale.total - sale.amountPaid) - sale.consumerBalance).abs() > 0.01) {
      return 'CHECK BALANCE';
    }
    if (sale.consumerBalance <= 0.005) return 'Paid';
    if (sale.amountPaid <= 0.005) return 'Unpaid';
    return 'Partial';
  }

  Future<void> _showSaleDetails(Sale sale) async {
    final logs = await LocalDatabase.instance.getPaymentLogs(sale.transactionUuid);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Transaction details'),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _detailLine('Customer', sale.customerName),
                _detailLine('Sale date', sale.createdAt),
                _detailLine('Meat / product', sale.product),
                _detailLine('Stall markings', sale.meatStallMarkings),
                _detailLine('Reference', sale.transactionUuid),
                _detailLine('Quantity (kg/head)', sale.quantity.toStringAsFixed(2)),
                _detailLine('Unit price', _money.format(sale.price)),
                const Divider(),
                _detailLine('Sales', _money.format(sale.total)),
                _detailLine('Paid', _money.format(sale.amountPaid)),
                _detailLine('Balance', _money.format(sale.consumerBalance)),
                _detailLine('Payment status', _paymentStatus(sale)),
                const Divider(),
                const Text('Additional payment history',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (logs.isEmpty)
                  const Text('No additional payment logs saved for this transaction.'),
                for (final log in logs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text('${log.paidAt}  •  ${_money.format(log.amount)}  •  ${log.method}'),
                  ),
                const SizedBox(height: 8),
                const Text('Payment history lists additional logged payments. '
                    'Initial sale payments may not have a separate payment log.',
                    style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => _printSaleReceipt(sale, logs),
            icon: const Icon(Icons.print),
            label: const Text('Print / Preview'),
          ),
          OutlinedButton.icon(
            onPressed: () => _exportSaleReceipt(sale, logs),
            icon: const Icon(Icons.picture_as_pdf),
            label: const Text('Export PDF'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  // Compact 58mm receipt. No database changes and no ESC/POS commands.
  Future<Uint8List> _thermalReceiptPdf(Sale sale, List<PaymentLog> logs) async {
    final document = pw.Document();
    pw.Widget item(String title, String value) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(title, style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
        pw.Text(value, style: const pw.TextStyle(fontSize: 8)),
      ]),
    );
    document.addPage(pw.MultiPage(
      pageFormat: _selectedPageFormat,
      margin: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      build: (_) => [
        pw.Center(child: pw.Text('MEAT LIVESTOCK', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold))),
        pw.Center(child: pw.Text('TRANSACTION RECEIPT', style: const pw.TextStyle(fontSize: 8))),
        pw.Divider(),
        item('Customer', sale.customerName),
        item('Date', sale.createdAt),
        item('Product', sale.product),
        item('Stall', sale.meatStallMarkings),
        item('Reference', sale.transactionUuid),
        item('Quantity', sale.quantity.toStringAsFixed(2)),
        item('Unit price', 'PHP ${sale.price.toStringAsFixed(2)}'),
        pw.Divider(),
        item('TOTAL', 'PHP ${sale.total.toStringAsFixed(2)}'),
        item('PAID', 'PHP ${sale.amountPaid.toStringAsFixed(2)}'),
        item('BALANCE', 'PHP ${sale.consumerBalance.toStringAsFixed(2)}'),
        item('Status', _paymentStatus(sale)),
        if (logs.isNotEmpty) ...[
          pw.Divider(),
          pw.Text('ADDITIONAL PAYMENTS', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
          for (final log in logs)
            item(log.paidAt, 'PHP ${log.amount.toStringAsFixed(2)} / ${log.method}'),
        ],
        pw.Divider(),
        pw.Center(child: pw.Text('Thank you!', style: const pw.TextStyle(fontSize: 8))),
      ],
    ));
    return document.save();
  }

  // Receipt generation is read-only and uses the selected sale's saved values.
  Future<Uint8List> _saleReceiptPdf(Sale sale, List<PaymentLog> logs) async {
    if (_thermalPaper) return _thermalReceiptPdf(sale, logs);
    final document = pw.Document();
    pw.Widget line(String label, String value) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 5),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(width: 140, child: pw.Text(label,
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
          pw.Expanded(child: pw.Text(value)),
        ],
      ),
    );
    // Built-in PDF fonts do not reliably support the peso sign; use PHP.
    String php(double amount) => 'PHP ${amount.toStringAsFixed(2)}';
    document.addPage(pw.MultiPage(
      pageFormat: _selectedPageFormat,
      margin: const pw.EdgeInsets.all(36),
      build: (context) => [
        pw.Text('MEAT LIVESTOCK MANAGEMENT',
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 5),
        pw.Text('Transaction Receipt', style: const pw.TextStyle(fontSize: 13)),
        pw.Divider(),
        line('Customer', sale.customerName),
        line('Sale date', sale.createdAt),
        line('Meat / product', sale.product),
        line('Stall markings', sale.meatStallMarkings),
        line('Reference', sale.transactionUuid),
        line('Quantity (kg/head)', sale.quantity.toStringAsFixed(2)),
        line('Unit price', php(sale.price)),
        pw.Divider(),
        line('Total sales', php(sale.total)),
        line('Amount paid', php(sale.amountPaid)),
        line('Remaining balance', php(sale.consumerBalance)),
        line('Payment status', _paymentStatus(sale)),
        pw.SizedBox(height: 14),
        pw.Text('Additional Payment History',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 7),
        if (logs.isEmpty)
          pw.Text('No additional payment logs saved for this transaction.'),
        for (final log in logs)
          pw.Text('${log.paidAt}  |  ${php(log.amount)}  |  ${log.method}'),
        pw.SizedBox(height: 12),
        pw.Text('Payment history lists additional logged payments. Initial sale '
            'payments may not have a separate payment log.',
            style: const pw.TextStyle(fontSize: 9)),
        pw.Text('Source: saved device records. Receipt does not modify records.',
            style: const pw.TextStyle(fontSize: 9)),
      ],
    ));
    return document.save();
  }

  Future<void> _printSaleReceipt(Sale sale, List<PaymentLog> logs) async {
    try {
      await Printing.layoutPdf(
        onLayout: (_) => _saleReceiptPdf(sale, logs),
        name: 'livestock_transaction_${sale.transactionUuid}',
      );
    } catch (e) {
      _showError('Transaction printing failed: $e');
    }
  }

  Future<void> _exportSaleReceipt(Sale sale, List<PaymentLog> logs) async {
    try {
      await Printing.sharePdf(
        bytes: await _saleReceiptPdf(sale, logs),
        filename: 'livestock_transaction_${sale.transactionUuid}.pdf',
      );
    } catch (e) {
      _showError('Transaction PDF export failed: $e');
    }
  }

  Widget _detailLine(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 12, color: Colors.black54)),
      SelectableText(value),
    ]),
  );

  Widget _compactTransactions() {
    final sales = _filteredSales.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (sales.isEmpty) {
      return const Padding(padding: EdgeInsets.all(16),
          child: Text('No matching records for this period.'));
    }
    return LayoutBuilder(builder: (context, constraints) {
      final narrow = constraints.maxWidth < 780;
      if (narrow) {
        return Column(children: [
          for (final sale in sales)
            Card(child: Padding(padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(sale.customerName, style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Text('Sales: ${_money.format(sale.total)}'),
                Text('Paid: ${_money.format(sale.amountPaid)}'),
                Text('Balance: ${_money.format(sale.consumerBalance)}'),
                Text('Status: ${_paymentStatus(sale)}'),
                Align(alignment: Alignment.centerRight,
                  child: TextButton.icon(onPressed: () => _showSaleDetails(sale),
                    icon: const Icon(Icons.visibility_outlined),
                    label: const Text('View details'))),
              ]))),
        ]);
      }
      return Column(children: [
        const Padding(padding: EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          child: Row(children: [
            Expanded(flex: 3, child: Text('Customer', style: TextStyle(fontWeight: FontWeight.bold))),
            Expanded(flex: 2, child: Text('Sales', style: TextStyle(fontWeight: FontWeight.bold))),
            Expanded(flex: 2, child: Text('Paid', style: TextStyle(fontWeight: FontWeight.bold))),
            Expanded(flex: 2, child: Text('Balance', style: TextStyle(fontWeight: FontWeight.bold))),
            Expanded(flex: 2, child: Text('Status', style: TextStyle(fontWeight: FontWeight.bold))),
            SizedBox(width: 95),
          ])),
        for (final sale in sales)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            decoration: const BoxDecoration(border: Border(
                bottom: BorderSide(color: Color(0xFFE1E8E3)))),
            child: Row(children: [
              Expanded(flex: 3, child: Text(sale.customerName,
                  overflow: TextOverflow.ellipsis)),
              Expanded(flex: 2, child: Text(_money.format(sale.total))),
              Expanded(flex: 2, child: Text(_money.format(sale.amountPaid))),
              Expanded(flex: 2, child: Text(_money.format(sale.consumerBalance))),
              Expanded(flex: 2, child: Text(_paymentStatus(sale))),
              TextButton(onPressed: () => _showSaleDetails(sale),
                  child: const Text('View details')),
            ]),
          ),
        const SizedBox(height: 10),
        Row(children: [
          const Expanded(flex: 3, child: Text('TOTAL',
              style: TextStyle(fontWeight: FontWeight.bold))),
          Expanded(flex: 2, child: Text(_money.format(sales.fold<double>(0, (a, s) => a + s.total)))),
          Expanded(flex: 2, child: Text(_money.format(sales.fold<double>(0, (a, s) => a + s.amountPaid)))),
          Expanded(flex: 2, child: Text(_money.format(sales.fold<double>(0, (a, s) => a + s.consumerBalance)))),
          const Expanded(flex: 2, child: SizedBox()),
          const SizedBox(width: 95),
        ]),
      ]);
    });
  }

  List<List<String>> _rows() {
    if (_kind == 'Sales & Balances per Transaction') return _transactionRows();
    if (_kind == 'Customer Statement') {
      final events = <({String date, String kind, String product, String reference, double debit, double credit})>[];
      for (final sale in _filteredSales) {
        events.add((date: sale.createdAt, kind: 'Purchase', product: sale.product,
          reference: sale.transactionUuid, debit: sale.total, credit: 0));
      }
      for (final payment in _filteredCollections) {
        final sale = _sales.where((s) => s.transactionUuid == payment.reference).firstOrNull;
        events.add((date: payment.date, kind: payment.source, product: sale?.product ?? '',
          reference: payment.reference, debit: 0, credit: payment.amount));
      }
      events.sort((a, b) => a.date.compareTo(b.date));
      return [
        ['Date', 'Type', 'Meat / Product', 'Sale reference', 'Sale (PHP)', 'Collection (PHP)'],
        for (final event in events)
          [event.date, event.kind, event.product, event.reference,
           event.debit == 0 ? '' : event.debit.toStringAsFixed(2),
           event.credit == 0 ? '' : event.credit.toStringAsFixed(2)],
      ];
    }
    if (_kind == 'Collections') {
      return [
        ['Payment date', 'Customer', 'Sale reference', 'Method / source', 'Amount (PHP)'],
        for (final c in _filteredCollections)
          [c.date, c.customer, c.reference, c.source, c.amount.toStringAsFixed(2)],
      ];
    }
    if (_kind == 'Balances') {
      final byCustomer = <String, List<Sale>>{};
      for (final s in _balanceSales) {
        byCustomer.putIfAbsent(s.customerName.trim().isEmpty ? 'Unnamed customer' : s.customerName.trim(), () => []).add(s);
      }
      return [
        ['Customer', 'Purchases (PHP)', 'Paid (PHP)', 'Balance (PHP)'],
        for (final entry in byCustomer.entries)
          [entry.key,
           entry.value.fold<double>(0, (a, s) => a + s.total).toStringAsFixed(2),
           entry.value.fold<double>(0, (a, s) => a + s.amountPaid).toStringAsFixed(2),
           entry.value.fold<double>(0, (a, s) => a + s.consumerBalance).toStringAsFixed(2)],
      ];
    }
    if (_kind == 'Summary') {
      return [
        ['Metric', 'Amount (PHP)'],
        ['Sales in selected period', _salesTotal.toStringAsFixed(2)],
        ['Collections in selected period', _collectionsTotal.toStringAsFixed(2)],
        ['Current outstanding balance (all dates)', _balanceTotal.toStringAsFixed(2)],
      ];
    }
    return [
      ['Sale date', 'Customer', 'Product', 'Quantity', 'Price (PHP)',
       'Total (PHP)', 'Paid (PHP)', 'Balance (PHP)', 'Payment status'],
      for (final s in _filteredSales)
        [s.createdAt, s.customerName, s.product, s.quantity.toStringAsFixed(2),
         s.price.toStringAsFixed(2), s.total.toStringAsFixed(2),
         s.amountPaid.toStringAsFixed(2), s.consumerBalance.toStringAsFixed(2),
         (s.total - s.amountPaid - s.consumerBalance).abs() > 0.01
             ? 'CHECK BALANCE'
             : s.consumerBalance <= 0.005
                 ? 'Paid'
                 : s.amountPaid <= 0.005 ? 'Unpaid' : 'Partial'],
    ];
  }

  String _csvCell(String s) => '"${s.replaceAll('"', '""')}"';
  String _csv() => _rows().map((row) => row.map(_csvCell).join(',')).join('\r\n');

  // Thermal report: one transaction/entry per block, never an 11-column table.
  Future<Uint8List> _thermalReportPdf() async {
    final document = pw.Document();
    final rows = _rows();
    final headings = rows.first;
    final blocks = <pw.Widget>[
      pw.Center(child: pw.Text('MEAT LIVESTOCK', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold))),
      pw.Center(child: pw.Text('$_kind REPORT', style: const pw.TextStyle(fontSize: 8))),
      pw.Text(_rangeLabel, style: const pw.TextStyle(fontSize: 7)),
      pw.Text('Customer: $_customer', style: const pw.TextStyle(fontSize: 7)),
      pw.Divider(),
    ];
    for (final row in rows.skip(1)) {
      blocks.add(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        for (var i = 0; i < headings.length && i < row.length; i++)
          if (row[i].trim().isNotEmpty)
            pw.Padding(padding: const pw.EdgeInsets.only(bottom: 2),
              child: pw.Text('${headings[i]}: ${row[i]}', style: const pw.TextStyle(fontSize: 7))),
        pw.Divider(),
      ]));
    }
    blocks.addAll([
      pw.Text('Sales: PHP ${_salesTotal.toStringAsFixed(2)}', style: const pw.TextStyle(fontSize: 7)),
      pw.Text('Collected: PHP ${_collectionsTotal.toStringAsFixed(2)}', style: const pw.TextStyle(fontSize: 7)),
      pw.Text('Balance: PHP ${_balanceTotal.toStringAsFixed(2)}', style: const pw.TextStyle(fontSize: 7)),
    ]);
    document.addPage(pw.MultiPage(
      pageFormat: _selectedPageFormat,
      margin: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      build: (_) => blocks,
    ));
    return document.save();
  }

  Future<Uint8List> _pdfBytes() async {
    if (_thermalPaper) return _thermalReportPdf();
    final document = pw.Document();
    final rows = _rows();
    document.addPage(pw.MultiPage(
      pageFormat: (_kind == 'Sales & Balances per Transaction' || _rows().first.length > 7)
          ? _selectedPageFormat.landscape : _selectedPageFormat,
      margin: const pw.EdgeInsets.all(30),
      build: (context) => [
        pw.Text('MEAT LIVESTOCK MANAGEMENT', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Text('$_kind Report', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.Text('Period: $_rangeLabel  |  Customer: $_customer  |  Meat: $_meatType'),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headers: rows.first,
          data: rows.skip(1).toList(),
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8),
          cellStyle: const pw.TextStyle(fontSize: 7),
          cellPadding: const pw.EdgeInsets.all(4),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
        ),
        pw.SizedBox(height: 12),
        pw.Text('Sales in period: PHP ${_salesTotal.toStringAsFixed(2)}'),
        pw.Text('Collections in period: PHP ${_collectionsTotal.toStringAsFixed(2)}'),
        pw.Text('Current outstanding balance: PHP ${_balanceTotal.toStringAsFixed(2)}'),
        pw.SizedBox(height: 12),
        pw.Text('Source: records currently saved on this device. Other devices may have newer unsynchronized records.',
            style: const pw.TextStyle(fontSize: 8)),
        pw.Text('Initial payments are assigned to sale dates when their original payment date is unavailable.',
            style: const pw.TextStyle(fontSize: 8)),
        if (_kind == 'Balances') pw.Text('Balances are current as saved locally, not historical balances for the selected period.',
            style: const pw.TextStyle(fontSize: 8)),
      ],
    ));
    return document.save();
  }

  Future<void> _print() async {
    try { await Printing.layoutPdf(onLayout: (_) => _pdfBytes(), name: 'livestock_${_kind.toLowerCase()}_report'); }
    catch (e) { _showError('Printing failed: $e'); }
  }
  Future<void> _sharePdf() async {
    try { await Printing.sharePdf(bytes: await _pdfBytes(), filename: 'livestock_${_kind.toLowerCase()}_${_date.format(_from)}.pdf'); }
    catch (e) { _showError('PDF export failed: $e'); }
  }
  Future<void> _copyCsv() async {
    await Clipboard.setData(ClipboardData(text: _csv()));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('CSV copied. Paste into a .csv file or spreadsheet.')));
  }
  void _showError(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  // Same all-record Overview totals previously displayed on Dashboard.
  // Read-only: uses the loaded device sales and does not change sync flags.
  Widget _reportsOverview() {
    final total = _sales.fold<double>(0, (v, s) => v + s.total);
    final collected = _sales.fold<double>(0, (v, s) => v + s.amountPaid);
    final outstanding = _sales.fold<double>(0, (v, s) => v + s.consumerBalance);
    Widget metric(String title, String value, IconData icon, Color color) =>
        Container(
          width: 250,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE4EBE7))),
          child: Row(children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 11,
                  fontWeight: FontWeight.w700, color: Color(0xFF708078))),
                const SizedBox(height: 5),
                FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                  child: Text(value, style: const TextStyle(fontSize: 23,
                    fontWeight: FontWeight.w800))),
              ])),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Overview', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
      const SizedBox(height: 5),
      const Text('All recorded sales, collections and customer activity'),
      const SizedBox(height: 14),
      if (_loading) const LinearProgressIndicator()
      else if (_error == null) Wrap(spacing: 12, runSpacing: 12, children: [
        metric('TOTAL SALES', _money.format(total), Icons.trending_up, const Color(0xFF176B45)),
        metric('COLLECTED', _money.format(collected), Icons.account_balance_wallet_outlined, const Color(0xFF2868A4)),
        metric('OUTSTANDING', _money.format(outstanding), Icons.receipt_long_outlined, const Color(0xFFB66A20)),
        metric('TRANSACTIONS', '${_sales.length}', Icons.shopping_bag_outlined, const Color(0xFF7356A4)),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final names = <String>{for (final s in _sales) if (s.customerName.trim().isNotEmpty) s.customerName.trim()}.toList()..sort();
    final rows = _rows();
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text('Reports & Printing', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 8),
      const Text('Read-only reports from saved device records. No server connection is required to print.'),
      const SizedBox(height: 16),
      _reportsOverview(),
      const SizedBox(height: 20),
      Wrap(spacing: 12, runSpacing: 12, children: [
        SizedBox(width: 210, child: DropdownButtonFormField<String>(
          initialValue: _kind, isExpanded: true, decoration: const InputDecoration(labelText: 'Report type', border: OutlineInputBorder()),
          items: ['Sales', 'Sales & Balances per Transaction', 'Collections', 'Summary', 'Balances', 'Customer Statement'].map((v) => DropdownMenuItem(value: v, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: (v) => setState(() => _kind = v ?? _kind))),
        SizedBox(width: 180, child: DropdownButtonFormField<String>(
          initialValue: _period, isExpanded: true, decoration: const InputDecoration(labelText: 'Period', border: OutlineInputBorder()),
          items: ['Daily', 'Weekly', 'Monthly', 'Custom'].map((v) => DropdownMenuItem(value: v, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: (v) => setState(() => _period = v ?? _period))),
        SizedBox(width: 230, child: DropdownButtonFormField<String>(
          initialValue: _customer, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Customer', border: OutlineInputBorder()),
          items: ['All customers', ...names].map((v) => DropdownMenuItem(value: v, child: Text(v, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: (v) => setState(() => _customer = v ?? _customer))),
        SizedBox(width: 210, child: DropdownButtonFormField<String>(
          initialValue: _meatType, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Meat type', border: OutlineInputBorder()),
          items: ['All meat types', 'Pork', 'Beef', 'Chicken', 'Other Products']
              .map((v) => DropdownMenuItem(value: v, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: (v) => setState(() => _meatType = v ?? _meatType))),
        OutlinedButton.icon(onPressed: () async {
          final picked = await showDatePicker(context: context, initialDate: _selected,
              firstDate: DateTime(2000), lastDate: DateTime(2100));
          if (picked != null) setState(() => _selected = picked);
        }, icon: const Icon(Icons.event), label: Text('Reference: ${_date.format(_selected)}')),
        if (_period == 'Custom') OutlinedButton.icon(onPressed: () async {
          final range = await showDateRangePicker(context: context,
            firstDate: DateTime(2000), lastDate: DateTime(2100),
            initialDateRange: DateTimeRange(start: _customStart ?? _selected, end: _customEnd ?? _selected));
          if (range != null) setState(() { _customStart = range.start; _customEnd = range.end; });
        }, icon: const Icon(Icons.date_range), label: const Text('Select date range')),
      ]),
      if (_kind == 'Customer Statement' && _customer == 'All customers')
        const Padding(padding: EdgeInsets.only(top: 10),
          child: Text('Select an individual customer to print their personal statement.',
            style: TextStyle(color: Colors.deepOrange))),
      const SizedBox(height: 12),
      Text('Selected period: $_rangeLabel'),
      const SizedBox(height: 12),
      if (_loading) const Center(child: CircularProgressIndicator())
      else if (_error != null) Text('Could not load reports: $_error')
      else ...[
        Wrap(spacing: 10, runSpacing: 10, children: [
          Chip(label: Text('Sales: ${_money.format(_salesTotal)}')),
          Chip(label: Text('Collections: ${_money.format(_collectionsTotal)}')),
          Chip(label: Text('Current balances: ${_money.format(_balanceTotal)}')),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(width: 180, child: DropdownButtonFormField<String>(
            initialValue: _paperSize, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Paper size', border: OutlineInputBorder()),
            items: ['Letter (Bond)', 'Legal (Bond)', 'A4', '58mm Thermal']
                .map((size) => DropdownMenuItem(value: size, child: Text(size))).toList(),
            onChanged: (size) => setState(() => _paperSize = size ?? _paperSize),
          )),
          FilledButton.icon(onPressed: _print, icon: const Icon(Icons.print), label: const Text('Print / Preview')),
          OutlinedButton.icon(onPressed: _sharePdf, icon: const Icon(Icons.picture_as_pdf), label: const Text('Export PDF')),
          OutlinedButton.icon(onPressed: _copyCsv, icon: const Icon(Icons.copy), label: const Text('Copy CSV')),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: 'Refresh local records'),
        ]),
        const SizedBox(height: 12),
        const Text('Collections include additional payment logs by payment date. Initial payments use sale dates where original dates are unavailable. Older incomplete payment logs may affect historical totals.',
          style: TextStyle(color: Colors.deepOrange)),
        const SizedBox(height: 8),
        const Text('Outstanding balances show current locally saved balances, regardless of the date filter.'),
        if (_kind == 'Sales & Balances per Transaction') ...[
          const SizedBox(height: 8),
          const Text('Each row represents one sale. Paid and balance are the current saved values; the date filter selects the original sale date. CHECK BALANCE flags records where sales minus paid differs from the stored balance. No records are modified.',
            style: TextStyle(color: Colors.deepOrange)),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 12),
        if (_kind == 'Sales & Balances per Transaction' || _kind == 'Sales')
          _compactTransactions()
        else ...[
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
            columns: [for (final heading in rows.first) DataColumn(label: Text(heading))],
            rows: [for (final row in rows.skip(1)) DataRow(cells: [for (final value in row) DataCell(Text(value))])],
          )),
          if (rows.length == 1) const Padding(padding: EdgeInsets.all(16), child: Text('No matching records for this period.')),
        ],
      ],
    ]);
  }
}
