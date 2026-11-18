// Read-only, offline-first period dashboard. No writes to existing data stores.
import 'package:flutter/material.dart';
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

  Widget _metric(String label, String value, IconData icon, Color tint) =>
      Container(
        width: 235,
        constraints: const BoxConstraints(minHeight: 128),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE0EAE3)),
          boxShadow: const [BoxShadow(color: Color(0x0A163E28), blurRadius: 18, offset: Offset(0, 5))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(color: tint.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, size: 20, color: tint),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(label, style: const TextStyle(color: Color(0xFF607469), fontSize: 12, fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 15),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
            child: Text(value, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: Color(0xFF1B2B24)))),
        ]),
      );

  Widget _recordCard({required IconData icon, required String title,
    required String subtitle, required String amount}) => Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          leading: CircleAvatar(
            backgroundColor: const Color(0xFFE7F3EA),
            child: Icon(icon, color: const Color(0xFF176B45)),
          ),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Padding(padding: const EdgeInsets.only(top: 5), child: Text(subtitle)),
          isThreeLine: true,
          trailing: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 125),
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight,
              child: Text(amount, style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF176B45))))),
        ),
      ),
    );

  Future<void> _printReport() async {
    final sales = _periodSales;
    final collections = _periodCollections;
    final salesTotal = sales.fold<double>(0, (sum, sale) => sum + sale.total);
    final collected = collections.fold<double>(0, (sum, entry) => sum + entry.amount);
    final currentBalance = sales.fold<double>(0, (sum, sale) => sum + sale.consumerBalance);
    final pdf = pw.Document();
    pdf.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, build: (_) => [
      pw.Text('Meat Livestock - $_period Sales & Collections',
        style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 8),
      pw.Text('Period: ${_date.format(_start)} to ${_date.format(_end.subtract(const Duration(days: 1)))}'),
      pw.Text('Sales: PHP ${salesTotal.toStringAsFixed(2)} | Collections: PHP ${collected.toStringAsFixed(2)}'),
      pw.Text('Current outstanding balance for period sales: PHP ${currentBalance.toStringAsFixed(2)}'),
      pw.SizedBox(height: 14),
      pw.Text('Sales', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
      pw.TableHelper.fromTextArray(headers: ['Date','Customer','Product','Total','Current balance'],
        data: sales.map((s) => [s.createdAt.substring(0, s.createdAt.length < 10 ? s.createdAt.length : 10),
          s.customerName, s.product, s.total.toStringAsFixed(2), s.consumerBalance.toStringAsFixed(2)]).toList(),
        cellStyle: const pw.TextStyle(fontSize: 8)),
      pw.SizedBox(height: 14),
      pw.Text('Collections', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
      pw.TableHelper.fromTextArray(headers: ['Date','Customer','Method','Amount'],
        data: collections.map((e) => [_date.format(e.date), e.sale.customerName,
          '${e.method}${e.inferred ? " (inferred date)" : ""}', e.amount.toStringAsFixed(2)]).toList(),
        cellStyle: const pw.TextStyle(fontSize: 8)),
      pw.SizedBox(height: 10),
      pw.Text('Initial payment dates are inferred from sale dates. Balances are current, not historical period-end balances.',
        style: const pw.TextStyle(fontSize: 8)),
    ]));
    await Printing.layoutPdf(onLayout: (_) => pdf.save());
  }

  @override
  Widget build(BuildContext context) {
    final periodSales = _periodSales;
    final collections = _periodCollections;
    final total = periodSales.fold<double>(0, (sum, s) => sum + s.total);
    final collected = collections.fold<double>(0, (sum, e) => sum + e.amount);
    final balance = periodSales.fold<double>(0, (sum, s) => sum + s.consumerBalance);
    return ListView(padding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < 600 ? 14 : 28, vertical: 24), children: [
      Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF176B45), Color(0xFF2C9362)]),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.analytics_outlined, color: Colors.white, size: 30),
          const SizedBox(height: 10),
          Text('Daily Sales & Collections', style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            color: Colors.white, fontWeight: FontWeight.w800)),
          const SizedBox(height: 7),
          const Text('Offline-first tracking from saved records. Online synchronization remains unchanged.',
            style: TextStyle(color: Color(0xFFE0F2E5))),
        ]),
      ),
      const SizedBox(height: 18),
      Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SegmentedButton<String>(segments: const [
          ButtonSegment(value: 'Daily', label: Text('Daily')),
          ButtonSegment(value: 'Weekly', label: Text('Weekly')),
          ButtonSegment(value: 'Monthly', label: Text('Monthly')),
        ], selected: {_period}, onSelectionChanged: (v) => setState(() => _period = v.first)),
        OutlinedButton.icon(onPressed: _pickDate, icon: const Icon(Icons.event), label: Text(_date.format(_anchor))),
        OutlinedButton.icon(onPressed: _loading ? null : _refresh, icon: const Icon(Icons.refresh), label: const Text('Refresh')),
        FilledButton.icon(onPressed: _loading || _error != null ? null : _printReport,
          icon: const Icon(Icons.print_outlined), label: const Text('Print / Save PDF')),
      ]),
      const SizedBox(height: 10),
      Text('Showing ${_date.format(_start)} to ${_date.format(_end.subtract(const Duration(days: 1)))}'),
      const SizedBox(height: 16),
      if (_loading) const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()))
      else if (_error != null) Text('Could not read local records: $_error')
      else ...[
        Wrap(spacing: 12, runSpacing: 12, children: [
          _metric('Sales in period', _money(total), Icons.point_of_sale_outlined, const Color(0xFF176B45)),
          _metric('Collections received in period', _money(collected), Icons.payments_outlined, const Color(0xFF2279A5)),
          _metric('Current balance of period sales', _money(balance), Icons.account_balance_wallet_outlined, const Color(0xFFB17B28)),
          _metric('Sales transactions', '${periodSales.length}', Icons.receipt_long_outlined, const Color(0xFF7158A7)),
        ]),
        const SizedBox(height: 12),
        const Text('Collections include payments on older sales when received during this period. Current balances are not historical snapshots.',
          style: TextStyle(fontSize: 12, color: Colors.black54)),
        const SizedBox(height: 22),
        Text('Sales transactions', style: Theme.of(context).textTheme.titleLarge),
        if (periodSales.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No sales recorded in this period.')),
        for (final s in periodSales) _recordCard(
          icon: Icons.shopping_basket_outlined,
          title: '${s.customerName.isEmpty ? "Unnamed customer" : s.customerName} • ${s.product}',
          subtitle: '${s.createdAt}\nPaid to date: ${_money(s.amountPaid)} • Current balance: ${_money(s.consumerBalance)}',
          amount: _money(s.total)),
        const SizedBox(height: 22),
        Text('Payment collections', style: Theme.of(context).textTheme.titleLarge),
        if (collections.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No payments recorded in this period.')),
        for (final e in collections) _recordCard(
          icon: Icons.payments_outlined,
          title: '${e.sale.customerName.isEmpty ? "Unnamed customer" : e.sale.customerName} • ${e.sale.product}',
          subtitle: '${_date.format(e.date)} • ${e.method}${e.inferred ? " (date inferred)" : ""}',
          amount: _money(e.amount)),
      ],
      const SizedBox(height: 80),
    ]);
  }
}
