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
  final Map<String, List<PaymentLog>> _paymentLogs = {};
  bool _loading = true;
  String? _error;
  String _kind = 'Sales';
  String _period = 'Daily';
  DateTime _selected = DateTime.now();
  DateTime? _customStart, _customEnd;
  String _customer = 'All customers';
  String _meatType = 'All meat types';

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
      final logsBySale = <String, List<PaymentLog>>{};
      for (final sale in sales) {
        final logs = await LocalDatabase.instance.getPaymentLogs(sale.transactionUuid);
        logsBySale[sale.transactionUuid] = logs;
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
      setState(() { _sales = sales; _collections = entries; _paymentLogs..clear()..addAll(logsBySale); _loading = false; });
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
      ['Sale date', 'Customer', 'Product', 'Quantity', 'Price (PHP)', 'Total (PHP)'],
      for (final s in _filteredSales)
        [s.createdAt, s.customerName, s.product, s.quantity.toStringAsFixed(2),
         s.price.toStringAsFixed(2), s.total.toStringAsFixed(2)],
    ];
  }

  List<List<String>> _paymentHistory(Sale sale) {
    final logs = [...?_paymentLogs[sale.transactionUuid]]
      ..sort((a, b) => a.paidAt.compareTo(b.paidAt));
    final logged = logs.fold<double>(0, (sum, log) => sum + log.amount);
    final initial = sale.amountPaid - logged;
    final rows = <List<String>>[
      ['Payment date', 'Description', 'Payment (PHP)', 'Balance after (PHP)'],
    ];
    var running = sale.total;
    if (initial > 0.005) {
      running -= initial;
      rows.add([sale.createdAt, 'Initial payment (date inferred)',
        initial.toStringAsFixed(2), running.toStringAsFixed(2)]);
    }
    for (final log in logs) {
      running -= log.amount;
      rows.add([log.paidAt, log.method, log.amount.toStringAsFixed(2),
        running.toStringAsFixed(2)]);
    }
    if (rows.length == 1) rows.add(['-', 'No recorded payments', '0.00', sale.total.toStringAsFixed(2)]);
    return rows;
  }

  String _transactionStatus(Sale sale) {
    if ((sale.total - sale.amountPaid - sale.consumerBalance).abs() > 0.01) return 'CHECK BALANCE';
    if (sale.consumerBalance <= 0.005) return 'Paid';
    return sale.amountPaid <= 0.005 ? 'Unpaid' : 'Partial';
  }

  String _fullyPaidDate(Sale sale) {
    if (_transactionStatus(sale) != 'Paid') return 'Not fully paid / unverified';
    final rows = _paymentHistory(sale).skip(1).where((r) => r[0] != '-').toList();
    if (rows.isEmpty) return 'Unknown';
    var running = sale.total;
    for (final row in rows) {
      running -= double.tryParse(row[2]) ?? 0;
      if (running <= 0.005) return row[1].contains('inferred') ? '${row[0]} (inferred)' : row[0];
    }
    return 'Unknown (incomplete payment history)';
  }

  Future<Uint8List> _singleTransactionPdf(Sale sale) async {
    final doc = pw.Document();
    final history = _paymentHistory(sale);
    doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32), build: (_) => [
      pw.Text('MEAT LIVESTOCK MANAGEMENT', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 8),
      pw.Text('Complete Transaction & Payment Statement', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 12),
      pw.Text('Customer: ${sale.customerName}'),
      pw.Text('Transaction reference: ${sale.transactionUuid}'),
      pw.Text('Sale date: ${sale.createdAt}'),
      pw.Text('Product: ${sale.product} | Stall markings: ${sale.meatStallMarkings}'),
      pw.Text('Quantity: ${sale.quantity.toStringAsFixed(2)} | Unit price: PHP ${sale.price.toStringAsFixed(2)}'),
      pw.SizedBox(height: 8),
      pw.Text('Total sale: PHP ${sale.total.toStringAsFixed(2)}'),
      pw.Text('Total paid (saved): PHP ${sale.amountPaid.toStringAsFixed(2)}'),
      pw.Text('Remaining balance (saved): PHP ${sale.consumerBalance.toStringAsFixed(2)}'),
      pw.Text('Status: ${_transactionStatus(sale)}'),
      pw.Text('Fully paid on: ${_fullyPaidDate(sale)}'),
      pw.SizedBox(height: 16),
      pw.Text('Payment history', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 6),
      pw.TableHelper.fromTextArray(headers: history.first, data: history.skip(1).toList(),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
        cellStyle: const pw.TextStyle(fontSize: 8)),
      pw.SizedBox(height: 12),
      pw.Text('Read-only statement from this device. Initial payment dates may be inferred. Older missing payment logs may prevent full historical reconstruction.', style: const pw.TextStyle(fontSize: 8)),
    ]));
    return doc.save();
  }

  Future<void> _showTransaction(Sale sale) async {
    final history = _paymentHistory(sale);
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Complete Transaction Summary'),
      content: SizedBox(width: 760, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        SelectableText('Customer: ${sale.customerName}\nReference: ${sale.transactionUuid}\nSale date: ${sale.createdAt}\nProduct: ${sale.product}\nStall markings: ${sale.meatStallMarkings}\nQuantity: ${sale.quantity.toStringAsFixed(2)} | Unit price: ${_money.format(sale.price)}'),
        const SizedBox(height: 12),
        Text('Total: ${_money.format(sale.total)}    Paid: ${_money.format(sale.amountPaid)}    Balance: ${_money.format(sale.consumerBalance)}'),
        Text('Status: ${_transactionStatus(sale)}'),
        Text('Fully paid on: ${_fullyPaidDate(sale)}'),
        const SizedBox(height: 14),
        const Text('Payment history', style: TextStyle(fontWeight: FontWeight.bold)),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
          columns: [for (final heading in history.first) DataColumn(label: Text(heading))],
          rows: [for (final row in history.skip(1)) DataRow(cells: [for (final value in row) DataCell(Text(value))])],
        )),
        const Text('Initial payment dates may be inferred. Missing older payment logs can affect the history.', style: TextStyle(fontSize: 12)),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        FilledButton.icon(onPressed: () async {
          try { await Printing.layoutPdf(onLayout: (_) => _singleTransactionPdf(sale), name: 'transaction_${sale.transactionUuid}'); }
          catch (e) { _showError('Printing failed: $e'); }
        }, icon: const Icon(Icons.print), label: const Text('Print transaction')),
      ],
    ));
  }

  String _csvCell(String s) => '"${s.replaceAll('"', '""')}"';
  String _csv() => _rows().map((row) => row.map(_csvCell).join(',')).join('\r\n');

  Future<Uint8List> _pdfBytes() async {
    final document = pw.Document();
    final rows = _rows();
    document.addPage(pw.MultiPage(
      pageFormat: _kind == 'Sales & Balances per Transaction' ? PdfPageFormat.a3.landscape : PdfPageFormat.a4,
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

  @override
  Widget build(BuildContext context) {
    final names = <String>{for (final s in _sales) if (s.customerName.trim().isNotEmpty) s.customerName.trim()}.toList()..sort();
    final rows = _rows();
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text('Reports & Printing', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 8),
      const Text('Read-only reports from saved device records. No server connection is required to print.'),
      const SizedBox(height: 16),
      Wrap(spacing: 12, runSpacing: 12, children: [
        SizedBox(width: 275, child: DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _kind, decoration: const InputDecoration(labelText: 'Report type', border: OutlineInputBorder()),
          items: ['Sales', 'Sales & Balances per Transaction', 'Collections', 'Summary', 'Balances', 'Customer Statement'].map((v) => DropdownMenuItem(value: v, child: Text(v, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: (v) => setState(() => _kind = v ?? _kind))),
        SizedBox(width: 180, child: DropdownButtonFormField<String>(
          initialValue: _period, decoration: const InputDecoration(labelText: 'Period', border: OutlineInputBorder()),
          items: ['Daily', 'Weekly', 'Monthly', 'Custom'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
          onChanged: (v) => setState(() => _period = v ?? _period))),
        SizedBox(width: 230, child: DropdownButtonFormField<String>(
          initialValue: _customer, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Customer', border: OutlineInputBorder()),
          items: ['All customers', ...names].map((v) => DropdownMenuItem(value: v, child: Text(v, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: (v) => setState(() => _customer = v ?? _customer))),
        SizedBox(width: 210, child: DropdownButtonFormField<String>(
          initialValue: _meatType,
          decoration: const InputDecoration(labelText: 'Meat type', border: OutlineInputBorder()),
          items: ['All meat types', 'Pork', 'Beef', 'Chicken', 'Other Products']
              .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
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
        Wrap(spacing: 8, runSpacing: 8, children: [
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
        if (_kind == 'Sales & Balances per Transaction') ...[
          const Text('Select View details to see all payments for one sale, including later payments outside the sale-date filter.'),
          const SizedBox(height: 8),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
            columns: const [DataColumn(label: Text('Sale date')), DataColumn(label: Text('Customer')),
              DataColumn(label: Text('Product')), DataColumn(label: Text('Sales')),
              DataColumn(label: Text('Paid')), DataColumn(label: Text('Balance')),
              DataColumn(label: Text('Status')), DataColumn(label: Text('Details'))],
            rows: [for (final sale in (_filteredSales.toList()..sort((a,b) => b.createdAt.compareTo(a.createdAt))))
              DataRow(cells: [DataCell(Text(sale.createdAt)), DataCell(Text(sale.customerName)),
                DataCell(Text(sale.product)), DataCell(Text(_money.format(sale.total))),
                DataCell(Text(_money.format(sale.amountPaid))), DataCell(Text(_money.format(sale.consumerBalance))),
                DataCell(Text(_transactionStatus(sale))),
                DataCell(TextButton(onPressed: () => _showTransaction(sale), child: const Text('View details')))])],
          )),
        ] else SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
          columns: [for (final heading in rows.first) DataColumn(label: Text(heading))],
          rows: [for (final row in rows.skip(1)) DataRow(cells: [for (final value in row) DataCell(Text(value))])],
        )),
        if (rows.length == 1) const Padding(padding: EdgeInsets.all(16), child: Text('No matching records for this period.')),
      ],
    ]);
  }
}
