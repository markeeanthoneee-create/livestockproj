// Read-only, offline-first period dashboard. No writes to existing data stores.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'main.dart' show Sale, PaymentLog, LocalDatabase;

class DailySalesCollectionsPage extends StatefulWidget {
  const DailySalesCollectionsPage({super.key});
  @override
  State<DailySalesCollectionsPage> createState() => _DailySalesCollectionsPageState();
}

class _CollectionEntry {
  final Sale sale;
  final DateTime date;
  final double amount;
  final String method;
  final bool inferred;
  const _CollectionEntry(this.sale, this.date, this.amount, this.method, this.inferred);
}

class _DailySalesCollectionsPageState extends State<DailySalesCollectionsPage> {
  String _period = 'Daily';
  String _paperSize = '58mm Thermal';

  bool get _thermalPaper => _paperSize == '58mm Thermal';
  PdfPageFormat get _selectedPageFormat {
    switch (_paperSize) {
      case 'A4': return PdfPageFormat.a4;
      case 'Legal (Bond)': return const PdfPageFormat(612, 1008);
      case '58mm Thermal': return PdfPageFormat(58 * PdfPageFormat.mm, 297 * PdfPageFormat.mm);
      default: return PdfPageFormat.letter;
    }
  }

  DateTime _anchor = DateTime.now();
  bool _loading = true;
  String? _error;
  List<Sale> _sales = [];
  List<_CollectionEntry> _collections = [];
  final _date = DateFormat('yyyy-MM-dd');
  String _money(double value) => '₱${NumberFormat('#,##0.00').format(value)}';

  @override
  void initState() { super.initState(); _refresh(); }

  DateTime? _parse(String value) => DateTime.tryParse(value);
  DateTime get _start {
    final day = DateTime(_anchor.year, _anchor.month, _anchor.day);
    if (_period == 'Monthly') return DateTime(day.year, day.month);
    if (_period == 'Weekly') return day.subtract(Duration(days: day.weekday - 1));
    return day;
  }
  DateTime get _end {
    if (_period == 'Monthly') return DateTime(_start.year, _start.month + 1);
    return _start.add(Duration(days: _period == 'Weekly' ? 7 : 1));
  }
  bool _inside(DateTime? date) => date != null && !date.isBefore(_start) && date.isBefore(_end);
  List<Sale> get _periodSales => _sales.where((s) => _inside(_parse(s.createdAt))).toList();
  List<_CollectionEntry> get _periodCollections => _collections.where((e) => _inside(e.date)).toList();

  Future<void> _refresh() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final sales = await LocalDatabase.instance.getSales();
      final entries = <_CollectionEntry>[];
      for (final sale in sales) {
        final logs = await LocalDatabase.instance.getPaymentLogs(sale.transactionUuid);
        final logged = logs.fold<double>(0, (sum, log) => sum + log.amount);
        final initial = sale.amountPaid - logged;
        final soldAt = _parse(sale.createdAt);
        // The original payment has no separate timestamp in the existing schema.
        // Attribute it to the sale date and mark it as inferred.
        if (initial > 0.005 && soldAt != null) {
          entries.add(_CollectionEntry(sale, soldAt, initial, 'Initial sale payment', true));
        }
        for (final PaymentLog log in logs) {
          final paidAt = _parse(log.paidAt);
          if (paidAt != null) entries.add(_CollectionEntry(sale, paidAt, log.amount, log.method, false));
        }
      }
      sales.sort((a,b) => b.createdAt.compareTo(a.createdAt));
      entries.sort((a,b) => b.date.compareTo(a.date));
      if (mounted) setState(() { _sales = sales; _collections = entries; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _pickDate() async {
    final chosen = await showDatePicker(context: context, initialDate: _anchor,
      firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (chosen != null && mounted) setState(() => _anchor = chosen);
  }

  Widget _metric(String label, String value) => Container(
    width: 220, padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFE2E9E5))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: Color(0xFF66786F), fontSize: 12)),
      const SizedBox(height: 7), Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
    ]),
  );

  Future<Uint8List> _reportPdf() async {
    final sales = _periodSales;
    final collections = _periodCollections;
    final salesTotal = sales.fold<double>(0, (sum, sale) => sum + sale.total);
    final collected = collections.fold<double>(0, (sum, entry) => sum + entry.amount);
    final currentBalance = sales.fold<double>(0, (sum, sale) => sum + sale.consumerBalance);
    final pdf = pw.Document();
    final thermal = _thermalPaper;
    final small = thermal ? 7.0 : 9.0;
    final range = '${_date.format(_start)} to ${_date.format(_end.subtract(const Duration(days: 1)))}';
    pdf.addPage(pw.MultiPage(
      pageFormat: _selectedPageFormat,
      margin: pw.EdgeInsets.all(thermal ? 8 : 36),
      build: (_) => [
        pw.Text('MEAT LIVESTOCK', style: pw.TextStyle(fontSize: thermal ? 10 : 18, fontWeight: pw.FontWeight.bold)),
        pw.Text('$_period Sales & Collections', style: pw.TextStyle(fontSize: thermal ? 8 : 13, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Text(range, style: pw.TextStyle(fontSize: small)),
        pw.Text('Sales: PHP ${salesTotal.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: small)),
        pw.Text('Collected: PHP ${collected.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: small)),
        pw.Text('Current balance: PHP ${currentBalance.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: small)),
        pw.SizedBox(height: 10),
        pw.Text('SALES', style: pw.TextStyle(fontSize: small + 1, fontWeight: pw.FontWeight.bold)),
        if (thermal) ...[
          for (final sale in sales) ...[
            pw.Divider(),
            pw.Text('${sale.customerName} / ${sale.product}', style: pw.TextStyle(fontSize: small)),
            pw.Text('${sale.createdAt.length >= 10 ? sale.createdAt.substring(0, 10) : sale.createdAt}  PHP ${sale.total.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: small)),
            pw.Text('Balance: PHP ${sale.consumerBalance.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: small)),
          ],
        ] else pw.TableHelper.fromTextArray(
          headers: ['Date', 'Customer', 'Product', 'Total', 'Current balance'],
          data: sales.map((sale) => [sale.createdAt.length >= 10 ? sale.createdAt.substring(0, 10) : sale.createdAt,
            sale.customerName, sale.product, sale.total.toStringAsFixed(2), sale.consumerBalance.toStringAsFixed(2)]).toList(),
          cellStyle: const pw.TextStyle(fontSize: 8)),
        pw.SizedBox(height: 12),
        pw.Text('COLLECTIONS', style: pw.TextStyle(fontSize: small + 1, fontWeight: pw.FontWeight.bold)),
        if (thermal) ...[
          for (final entry in collections) ...[
            pw.Divider(),
            pw.Text(entry.sale.customerName, style: pw.TextStyle(fontSize: small)),
            pw.Text('${_date.format(entry.date)} PHP ${entry.amount.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: small)),
            pw.Text('${entry.method}${entry.inferred ? " (inferred date)" : ""}', style: pw.TextStyle(fontSize: small)),
          ],
        ] else pw.TableHelper.fromTextArray(
          headers: ['Date', 'Customer', 'Method', 'Amount'],
          data: collections.map((entry) => [_date.format(entry.date), entry.sale.customerName,
            '${entry.method}${entry.inferred ? " (inferred date)" : ""}', entry.amount.toStringAsFixed(2)]).toList(),
          cellStyle: const pw.TextStyle(fontSize: 8)),
        pw.SizedBox(height: 10),
        pw.Text('Initial payment dates may be inferred from sale dates. Balances are current, not historical period-end balances.',
          style: pw.TextStyle(fontSize: thermal ? 6 : 8)),
      ],
    ));
    return pdf.save();
  }

  Future<void> _printReport() async {
    try {
      await Printing.layoutPdf(onLayout: (_) => _reportPdf(), name: 'livestock_daily_sales_collections');
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Printing failed: $error')));
    }
  }

  Future<void> _exportPdf() async {
    try {
      await Printing.sharePdf(bytes: await _reportPdf(),
        filename: 'livestock_${_period.toLowerCase()}_sales_collections_${_date.format(_start)}.pdf');
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PDF export failed: $error')));
    }
  }

  Future<void> _copyCsv() async {
    String csv(String value) => '"${value.replaceAll('"', '""')}"';
    final lines = <String>[
      'Type,Date,Customer,Product or method,Total,Current balance',
      for (final sale in _periodSales)
        ['Sale', sale.createdAt, sale.customerName, sale.product,
          sale.total.toStringAsFixed(2), sale.consumerBalance.toStringAsFixed(2)].map(csv).join(','),
      for (final entry in _periodCollections)
        ['Collection', _date.format(entry.date), entry.sale.customerName,
          '${entry.method}${entry.inferred ? " (inferred date)" : ""}',
          entry.amount.toStringAsFixed(2), ''].map(csv).join(','),
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\r\n')));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Daily Sales & Collections CSV copied to clipboard.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final periodSales = _periodSales;
    final collections = _periodCollections;
    final total = periodSales.fold<double>(0, (sum, s) => sum + s.total);
    final collected = collections.fold<double>(0, (sum, e) => sum + e.amount);
    final balance = periodSales.fold<double>(0, (sum, s) => sum + s.consumerBalance);
    return ListView(padding: const EdgeInsets.all(24), children: [
      Text('Daily Sales & Collections', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      const Text('Offline-first tracking from saved records. Online synchronization remains unchanged.'),
      const SizedBox(height: 18),
      Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SegmentedButton<String>(segments: const [
          ButtonSegment(value: 'Daily', label: Text('Daily')),
          ButtonSegment(value: 'Weekly', label: Text('Weekly')),
          ButtonSegment(value: 'Monthly', label: Text('Monthly')),
        ], selected: {_period}, onSelectionChanged: (v) => setState(() => _period = v.first)),
        OutlinedButton.icon(onPressed: _pickDate, icon: const Icon(Icons.event), label: Text(_date.format(_anchor))),
        OutlinedButton.icon(onPressed: _loading ? null : _refresh, icon: const Icon(Icons.refresh), label: const Text('Refresh')),
        SizedBox(width: 225, child: DropdownButtonFormField<String>(
          initialValue: _paperSize, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Paper size', border: OutlineInputBorder()),
          items: ['58mm Thermal', 'Letter (Bond)', 'Legal (Bond)', 'A4']
              .map((size) => DropdownMenuItem(value: size, child: Text(size))).toList(),
          onChanged: (size) => setState(() => _paperSize = size ?? _paperSize),
        )),
        FilledButton.icon(onPressed: _loading || _error != null ? null : _printReport,
          icon: const Icon(Icons.print), label: const Text('Print / Preview')),
        OutlinedButton.icon(onPressed: _loading || _error != null ? null : _exportPdf,
          icon: const Icon(Icons.picture_as_pdf), label: const Text('Export PDF')),
        OutlinedButton.icon(onPressed: _loading || _error != null ? null : _copyCsv,
          icon: const Icon(Icons.copy), label: const Text('Copy CSV')),
      ]),
      const SizedBox(height: 10),
      Text('Showing ${_date.format(_start)} to ${_date.format(_end.subtract(const Duration(days: 1)))}'),
      const SizedBox(height: 16),
      if (_loading) const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()))
      else if (_error != null) Text('Could not read local records: $_error')
      else ...[
        Wrap(spacing: 12, runSpacing: 12, children: [
          _metric('Sales in period', _money(total)),
          _metric('Collections received in period', _money(collected)),
          _metric('Current balance of period sales', _money(balance)),
          _metric('Sales transactions', '${periodSales.length}'),
        ]),
        const SizedBox(height: 12),
        const Text('Collections include payments on older sales when received during this period. Current balances are not historical snapshots.',
          style: TextStyle(fontSize: 12, color: Colors.black54)),
        const SizedBox(height: 22),
        Text('Sales transactions', style: Theme.of(context).textTheme.titleLarge),
        if (periodSales.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No sales recorded in this period.')),
        for (final s in periodSales) Card(child: ListTile(
          title: Text('${s.customerName.isEmpty ? "Unnamed customer" : s.customerName} • ${s.product}'),
          subtitle: Text('${s.createdAt}\nPaid to date: ${_money(s.amountPaid)} • Current balance: ${_money(s.consumerBalance)}'),
          isThreeLine: true, trailing: Text(_money(s.total), style: const TextStyle(fontWeight: FontWeight.bold)))),
        const SizedBox(height: 22),
        Text('Payment collections', style: Theme.of(context).textTheme.titleLarge),
        if (collections.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No payments recorded in this period.')),
        for (final e in collections) Card(child: ListTile(
          title: Text('${e.sale.customerName.isEmpty ? "Unnamed customer" : e.sale.customerName} • ${e.sale.product}'),
          subtitle: Text('${_date.format(e.date)} • ${e.method}${e.inferred ? " (date inferred)" : ""}'),
          trailing: Text(_money(e.amount), style: const TextStyle(fontWeight: FontWeight.bold)))),
      ],
      const SizedBox(height: 80),
    ]);
  }
}
