import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'main.dart';

/// Separate, opt-in backup interface. No background database writes.
class BackupRestorePanel extends StatefulWidget {
  final Future<void> Function() onRestored;
  const BackupRestorePanel({super.key, required this.onRestored});
  @override
  State<BackupRestorePanel> createState() => _BackupRestorePanelState();
}

class _BackupRestorePanelState extends State<BackupRestorePanel> {
  bool _busy = false;
  String _message = 'Backups contain the records stored on this device/browser only.';

  Future<Map<String, dynamic>> _snapshot() async {
    final sales = await LocalDatabase.instance.getSales();
    final logs = <PaymentLog>[];
    for (final sale in sales) {
      logs.addAll(await LocalDatabase.instance.getPaymentLogs(sale.transactionUuid));
    }
    return {
      'format': 'meat_livestock_customer_backup',
      'version': 1,
      'exported_at': DateTime.now().toIso8601String(),
      'sales': sales.map((s) => s.toMap()).toList(),
      'payments': logs.map((p) => p.toMap()).toList(),
    };
  }

  Future<void> _run(Future<String> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await work();
      if (mounted) setState(() => _message = result);
    } catch (error) {
      if (mounted) setState(() => _message = 'Operation failed; no existing records were intentionally changed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _save(Uint8List bytes, String name, String extension) async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'Save customer records backup',
      fileName: name,
      type: FileType.custom,
      allowedExtensions: [extension],
      bytes: bytes,
    );
    if (path == null) return 'Save cancelled.';
    return 'Backup saved: $name. Keep a copy outside this device.';
  }

  Future<String> _exportJson() async {
    final data = await _snapshot();
    final name = 'livestock_customer_backup_${DateTime.now().toIso8601String().substring(0, 10)}.json';
    return _save(Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(data))), name, 'json');
  }

  String _csvCell(Object? value) => '"${(value ?? '').toString().replaceAll('"', '""')}"';
  Future<String> _exportCsv() async {
    final data = await _snapshot();
    final sales = data['sales'] as List;
    final payments = data['payments'] as List;
    final lines = <String>[
      'record_type,transaction_uuid,payment_uuid,customer_name,meat_stall_markings,product,category,quantity,price,total,amount_paid,consumer_balance,created_at,payment_date,payment_amount,balance_before,balance_after,paid_at,payment_method,sync_status',
    ];
    for (final raw in sales) {
      final s = raw as Map<String, Object?>;
      final cells = <Object?>['sale', s['transaction_uuid'], '', s['customer_name'], s['meat_stall_markings'], s['product'], s['category'], s['quantity'], s['price'], s['total'], s['amount_paid'], s['consumer_balance'], s['created_at'], s['payment_date'], '', '', '', '', '', s['sync_status']];
      lines.add(cells.map(_csvCell).join(','));
    }
    for (final raw in payments) {
      final p = raw as Map<String, Object?>;
      final cells = <Object?>['payment', p['transaction_uuid'], p['payment_uuid'], p['customer_name'], '', '', '', '', '', '', '', '', '', '', p['amount'], p['balance_before'], p['balance_after'], p['paid_at'], p['payment_method'], p['sync_status']];
      lines.add(cells.map(_csvCell).join(','));
    }
    final name = 'livestock_customer_records_${DateTime.now().toIso8601String().substring(0, 10)}.csv';
    return _save(Uint8List.fromList(utf8.encode('\uFEFF${lines.join('\r\n')}')), name, 'csv');
  }

  Future<String> _restore() async {
    final selected = await FilePicker.platform.pickFiles(
      type: FileType.custom, allowedExtensions: ['json'], withData: true);
    if (selected == null || selected.files.isEmpty) return 'Restore cancelled.';
    final bytes = selected.files.single.bytes;
    if (bytes == null) throw const FormatException('Unable to read selected backup file.');
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map || decoded['format'] != 'meat_livestock_customer_backup' ||
        decoded['version'] != 1 || decoded['sales'] is! List || decoded['payments'] is! List) {
      throw const FormatException('This is not a supported customer backup.');
    }
    final sales = <Sale>[];
    for (final raw in decoded['sales'] as List) {
      if (raw is! Map) throw const FormatException('Invalid sale in backup.');
      final s = Sale.fromMap(Map<String, Object?>.from(raw));
      if (s.transactionUuid.isEmpty || s.total < 0 || s.amountPaid < 0 || s.consumerBalance < 0) {
        throw const FormatException('Invalid sale values in backup.');
      }
      sales.add(s);
    }
    final payments = <PaymentLog>[];
    for (final raw in decoded['payments'] as List) {
      if (raw is! Map) throw const FormatException('Invalid payment in backup.');
      final p = PaymentLog.fromMap(Map<String, Object?>.from(raw));
      if (p.amount <= 0) throw const FormatException('Invalid payment amount in backup.');
      payments.add(p);
    }
    if (!mounted) return 'Restore cancelled.';
    final confirmed = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Restore missing records?'),
      content: Text('Backup contains ${sales.length} sales and ${payments.length} payment logs. '
        'Existing transactions and payments with matching IDs will be kept unchanged. '
        'Only missing records will be added. Continue?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Restore missing records')),
      ],
    ));
    if (confirmed != true) return 'Restore cancelled.';
    final counts = await LocalDatabase.instance.restoreMissingBackupRecords(sales, payments);
    await widget.onRestored();
    return 'Restore completed: ${counts['sales']} new sales and ${counts['payments']} new payment logs. Existing records kept.';
  }

  @override
  Widget build(BuildContext context) => Card(child: Padding(
    padding: const EdgeInsets.all(16),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Customer Records — Backup & Restore', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      const Text('JSON can be restored. CSV is for Excel review. These exports include locally stored sales and logged payments; they do not automatically include records stored only on other devices or the server.'),
      const SizedBox(height: 12),
      Wrap(spacing: 10, runSpacing: 10, children: [
        OutlinedButton.icon(onPressed: _busy ? null : () => _run(_exportJson), icon: const Icon(Icons.backup_outlined), label: const Text('Backup JSON')),
        OutlinedButton.icon(onPressed: _busy ? null : () => _run(_exportCsv), icon: const Icon(Icons.table_view_outlined), label: const Text('Export CSV')),
        OutlinedButton.icon(onPressed: _busy ? null : () => _run(_restore), icon: const Icon(Icons.restore_outlined), label: const Text('Restore JSON')),
      ]),
      const SizedBox(height: 10),
      Text(_message),
      if (_busy) const LinearProgressIndicator(),
    ]),
  ));
}
