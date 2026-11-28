// Additive 58mm ESC/POS Bluetooth Classic (SPP) printing for Android.
// Existing PDF receipts remain available on all platforms.
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'main.dart' show Sale, PaymentLog, LocalDatabase;
import 'customer_receipts.dart';
import 'bond_paper_receipts.dart';

class ThermalReceipts {
  static const _channel = MethodChannel('livestock/thermal_bluetooth');
  static final _money = NumberFormat('#,##0.00');
  static const _columns = 32; // Standard 58mm paper, Font A
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static String _clean(String s) => s
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('₱', 'PHP ')
      .replaceAll(RegExp(r'[–—]'), '-')
      .replaceAll(RegExp(r'[^\x0A\x20-\x7E]'), '');
  static String _short(String s, [int max = _columns]) => _clean(s).length <= max ? _clean(s) : _clean(s).substring(0, max);
  static String _center(String s) { final v = _short(s); return ' ' * ((_columns - v.length) ~/ 2) + v; }
  static String _pair(String a, String b) {
    final right = _short(b, 18);
    final left = _short(a, _columns - right.length - 1);
    return left + (' ' * (_columns - left.length - right.length)) + right;
  }
  static String _amount(double n) => 'PHP ${_money.format(n)}';
  static String _receiptText({required String title, required List<String> lines}) => [
    _center('MEAT LIVESTOCK'), _center('MANAGEMENT'), _center(title),
    '-' * _columns, ...lines, '-' * _columns,
    _center('Thank you!'), '', '', '',
  ].expand((line) {
    final clean = _clean(line);
    return clean.split('\n').expand((part) => part.isEmpty
        ? <String>['']
        : <String>[for (int i = 0; i < part.length; i += _columns)
            part.substring(i, i + _columns < part.length ? i + _columns : part.length)]);
  }).join('\n');

  static Future<String> _saleText(Sale sale) async {
    final logs = await LocalDatabase.instance.getPaymentLogs(sale.transactionUuid);
    final collected = logs.fold<double>(0, (sum, log) => sum + log.amount);
    final originalPaid = (sale.amountPaid - collected).clamp(0.0, sale.total).toDouble();
    final due = await CustomerReceipts.dueDate(sale.transactionUuid);
    return _receiptText(title: 'SALES RECEIPT', lines: [
      'Receipt: SALE-${sale.transactionUuid}',
      'Date: ${_short(sale.createdAt)}',
      'Customer: ${_short(sale.customerName)}',
      'Markings: ${_short(sale.meatStallMarkings)}',
      '-' * _columns,
      'Product: ${_short(sale.product)}',
      'Category: ${_short(sale.category)}',
      _pair('Qty / Weight', sale.quantity.toStringAsFixed(2)),
      _pair('Unit Price', _amount(sale.price)),
      _pair('TOTAL', _amount(sale.total)),
      _pair('Initial Paid', _amount(originalPaid)),
      _pair('Current Paid', _amount(sale.amountPaid)),
      _pair('BALANCE', _amount(sale.consumerBalance)),
      'Due: ${due ?? 'Not specified'}',
      '', 'Received by: _______________', 'Customer: __________________',
    ]);
  }

  static String _collectionText(PaymentLog payment) => _receiptText(title: 'COLLECTION RECEIPT', lines: [
    'Receipt: COL-${payment.paymentUuid}',
    'Sale: ${payment.transactionUuid}',
    'Customer: ${_short(payment.customerName)}',
    'Date: ${_short(payment.paidAt)}',
    'Method: ${_short(payment.method)}',
    '-' * _columns,
    _pair('Before', _amount(payment.balanceBefore)),
    _pair('COLLECTED', _amount(payment.amount)),
    _pair('BALANCE', _amount(payment.balanceAfter)),
    '', 'Collected by: ______________', 'Customer: __________________',
  ]);

  static Uint8List _escPos(String text) {
    // ESC @ reset, ESC 2 standard line spacing, ESC t 0 code page 0,
    // normal 32-column font, printable ASCII, and paper feed.
    return Uint8List.fromList([27,64,27,50,27,116,0,27,77,0,
      ...latin1.encode(_clean(text)), 10,10,10]);
  }

  static Future<void> _print(BuildContext context, String text) async {
    if (!supported) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Direct Bluetooth thermal printing is available on Android. Use PDF printing on Web.')));
      }
      return;
    }
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('pairedPrinters');
      final printers = (raw ?? []).whereType<Map>().map((p) => <String,String>{
        'name': p['name'].toString(), 'address': p['address'].toString(),
      }).toList();
      if (!context.mounted) return;
      if (printers.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No paired printers. Pair your 58mm printer in Android Bluetooth settings first.')));
        return;
      }
      final address = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Select paired thermal printer'),
        content: SizedBox(width: 340, child: ListView(shrinkWrap: true, children: printers.map((p) =>
          ListTile(title: Text(p['name']!), subtitle: Text(p['address']!),
            onTap: () => Navigator.pop(ctx, p['address']))).toList())),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
      ));
      if (address == null) return;
      await _channel.invokeMethod<bool>('printBytes', {'address': address, 'bytes': _escPos(text)});
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Receipt sent to thermal printer.')));
      }
    } on PlatformException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Bluetooth printer: ${e.message ?? e.code}')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Thermal printing failed: $e')));
      }
    }
  }

  static Future<void> sale(BuildContext context, Sale sale) async {
    final receiptText = await _saleText(sale);
    if (!context.mounted) return;
    await _print(context, receiptText);
  }
  static Future<void> collection(BuildContext context, PaymentLog payment) async => _print(context, _collectionText(payment));

  static Future<void> chooseSale(BuildContext context, Sale sale) async {
    final mode = await _choose(context);
    if (mode == 'pdf') await CustomerReceipts.salesReceipt(sale);
    if (mode == 'a4') await BondPaperReceipts.sale(sale, BondPaperSize.a4);
    if (mode == 'letter') await BondPaperReceipts.sale(sale, BondPaperSize.letter);
    if (mode == 'legal') await BondPaperReceipts.sale(sale, BondPaperSize.legal);
    if (mode == 'thermal' && context.mounted) await ThermalReceipts.sale(context, sale);
  }
  static Future<void> chooseCollection(BuildContext context, PaymentLog payment) async {
    final mode = await _choose(context);
    if (mode == 'pdf') await CustomerReceipts.collectionReceipt(payment);
    if (mode == 'a4') await BondPaperReceipts.collection(payment, BondPaperSize.a4);
    if (mode == 'letter') await BondPaperReceipts.collection(payment, BondPaperSize.letter);
    if (mode == 'legal') await BondPaperReceipts.collection(payment, BondPaperSize.legal);
    if (mode == 'thermal' && context.mounted) await ThermalReceipts.collection(context, payment);
  }
  static Future<String?> _choose(BuildContext context) => showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Print receipt'),
      content: SizedBox(width: 340, child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: const Text('Existing PDF / A4'),
          onTap: () => Navigator.pop(ctx, 'pdf')),
        ListTile(title: const Text('A4 Bond Paper (210 x 297 mm)'),
          onTap: () => Navigator.pop(ctx, 'a4')),
        ListTile(title: const Text('Short Bond / Letter (8.5 x 11 in)'),
          onTap: () => Navigator.pop(ctx, 'letter')),
        ListTile(title: const Text('Long Bond / Legal (8.5 x 14 in)'),
          onTap: () => Navigator.pop(ctx, 'legal')),
        if (supported) ListTile(title: const Text('58mm Bluetooth Thermal'),
          onTap: () => Navigator.pop(ctx, 'thermal')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
    ));
}
