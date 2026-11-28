import 'old_customer_balances.dart';
import 'admin_page.dart';
import 'thermal_receipts.dart';
import 'daily_sales_collections.dart';
import 'livestock_theme.dart';
import 'reports.dart';
import 'customer_receipts.dart';
import 'backup_restore.dart';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LivestockApp());
}

class LivestockApp extends StatelessWidget {
  const LivestockApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Meat Livestock System',
      debugShowCheckedModeBanner: false,
      theme: LivestockTheme.light,
      home: const DashboardPage(),
    );
  }
}

// Alias kept for the default Flutter widget test, which expects MyApp.
class MyApp extends LivestockApp {
  const MyApp({super.key});
}

class Sale {
  final int? id;
  final String transactionUuid;
  final String customerName;
  final String meatStallMarkings;
  final double amountPaid;
  final double consumerBalance;
  final String product;
  final String category;
  final double quantity;
  final double price;
  final double total;
  final String createdAt;
  final String paymentDate;
  final String syncStatus;

  const Sale({
    this.id,
    required this.transactionUuid,
    this.customerName = '',
    this.meatStallMarkings = '',
    this.amountPaid = 0,
    this.consumerBalance = 0,
    required this.product,
    required this.category,
    required this.quantity,
    required this.price,
    required this.total,
    required this.createdAt,
    required this.paymentDate,
    this.syncStatus = 'pending',
  });

  Map<String, Object?> toMap() => {
    'transaction_uuid': transactionUuid,
    'customer_name': customerName,
    'meat_stall_markings': meatStallMarkings,
    'amount_paid': amountPaid,
    'consumer_balance': consumerBalance,
    'product': product,
    'category': category,
    'quantity': quantity,
    'price': price,
    'total': total,
    'created_at': createdAt,
    'payment_date': paymentDate,
    'sync_status': syncStatus,
  };

  factory Sale.fromMap(Map<String, Object?> map) => Sale(
    id: (map['id'] as num?)?.toInt(),
    transactionUuid:
        (map['transaction_uuid'] as String?) ?? 'local-${map['id']}',
    customerName: (map['customer_name'] as String?) ?? '',
    meatStallMarkings: (map['meat_stall_markings'] as String?) ?? '',
    amountPaid: ((map['amount_paid'] as num?) ?? 0).toDouble(),
    consumerBalance: ((map['consumer_balance'] as num?) ?? 0).toDouble(),
    product: map['product'] as String,
    category: map['category'] as String,
    quantity: (map['quantity'] as num).toDouble(),
    price: (map['price'] as num).toDouble(),
    total: (map['total'] as num).toDouble(),
    createdAt: map['created_at'] as String,
    paymentDate:
        (map['payment_date'] as String?) ??
        ((map['created_at'] as String?) ?? DateTime.now().toIso8601String())
            .split('T')
            .first,
    syncStatus: (map['sync_status'] as String?) ?? 'pending',
  );
}

class PaymentLog {
  final String paymentUuid;
  final String transactionUuid;
  final String customerName;
  final double amount;
  final double balanceBefore;
  final double balanceAfter;
  final String paidAt;
  final String method;
  final String syncStatus;

  const PaymentLog({
    required this.paymentUuid,
    required this.transactionUuid,
    required this.customerName,
    required this.amount,
    required this.balanceBefore,
    required this.balanceAfter,
    required this.paidAt,
    this.method = 'Cash',
    this.syncStatus = 'pending',
  });

  Map<String, Object?> toMap() => {
    'payment_uuid': paymentUuid,
    'transaction_uuid': transactionUuid,
    'customer_name': customerName,
    'amount': amount,
    'balance_before': balanceBefore,
    'balance_after': balanceAfter,
    'paid_at': paidAt,
    'payment_method': method,
    'sync_status': syncStatus,
  };

  factory PaymentLog.fromMap(Map<String, Object?> map) => PaymentLog(
    paymentUuid: (map['payment_uuid'] ?? '').toString(),
    transactionUuid: (map['transaction_uuid'] ?? '').toString(),
    customerName: (map['customer_name'] ?? '').toString(),
    amount: double.parse(map['amount'].toString()),
    balanceBefore: double.parse(map['balance_before'].toString()),
    balanceAfter: double.parse(map['balance_after'].toString()),
    paidAt: (map['paid_at'] ?? '').toString(),
    method: (map['payment_method'] ?? 'Cash').toString(),
    syncStatus: (map['sync_status'] ?? 'synced').toString(),
  );
}

class LocalDatabase {
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();

  Database? _database;
  static const String _webSalesKey = 'meat_livestock_sales_v1';
  static const String _webReconciliationArchiveKey =
      'livestock_reconciled_sales_archive_v1';
  static const String _paymentTableSql = '''
    CREATE TABLE IF NOT EXISTS customer_payment_logs (
      payment_uuid TEXT PRIMARY KEY, transaction_uuid TEXT NOT NULL,
      customer_name TEXT NOT NULL, amount REAL NOT NULL,
      balance_before REAL NOT NULL, balance_after REAL NOT NULL,
      paid_at TEXT NOT NULL, payment_method TEXT NOT NULL DEFAULT 'Cash',
      sync_status TEXT NOT NULL DEFAULT 'pending'
    )
  ''';

  // Android uses SQLite. Web uses browser storage via SharedPreferences.
  Future<Database> get database async {
    if (kIsWeb) {
      throw UnsupportedError(
        'The native database getter is not available on Web.',
      );
    }
    if (_database != null) return _database!;

    final dbPath = await getDatabasesPath();
    final dbFilePath = p.join(dbPath, 'meat_livestock.db');
    _database = await openDatabase(
      dbFilePath,
      version: 6,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE sales (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            product TEXT NOT NULL,
            category TEXT NOT NULL,
            quantity REAL NOT NULL,
            price REAL NOT NULL,
            total REAL NOT NULL,
            amount_paid REAL NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            sync_status TEXT NOT NULL DEFAULT 'pending',
            transaction_uuid TEXT UNIQUE,
            customer_name TEXT NOT NULL DEFAULT '',
            meat_stall_markings TEXT NOT NULL DEFAULT '',
            consumer_balance REAL NOT NULL DEFAULT 0,
            payment_date TEXT NOT NULL DEFAULT ''
          )
        ''');
        await db.execute(_paymentTableSql);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE sales ADD COLUMN transaction_uuid TEXT',
          );
          final rows = await db.query('sales', columns: ['id']);
          for (final row in rows) {
            final uuid =
                '${DateTime.now().microsecondsSinceEpoch}-${row['id']}-${Random.secure().nextInt(0x7fffffff)}';
            await db.update(
              'sales',
              {'transaction_uuid': uuid},
              where: 'id = ?',
              whereArgs: [row['id']],
            );
          }
          await db.execute(
            'CREATE UNIQUE INDEX IF NOT EXISTS idx_sales_transaction_uuid ON sales(transaction_uuid)',
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            "ALTER TABLE sales ADD COLUMN customer_name TEXT NOT NULL DEFAULT ''",
          );
          await db.execute(
            "ALTER TABLE sales ADD COLUMN meat_stall_markings TEXT NOT NULL DEFAULT ''",
          );
          await db.execute(
            'ALTER TABLE sales ADD COLUMN consumer_balance REAL NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 4) {
          await db.execute(
            'ALTER TABLE sales ADD COLUMN amount_paid REAL NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 6) {
          await db.execute(_paymentTableSql);
        }
        if (oldVersion < 5) {
          await db.execute(
            "ALTER TABLE sales ADD COLUMN payment_date TEXT NOT NULL DEFAULT ''",
          );
          await db.execute(
            "UPDATE sales SET payment_date = substr(created_at, 1, 10) WHERE payment_date = ''",
          );
        }
      },
    );
    return _database!;
  }

  Future<List<Map<String, Object?>>> _readWebRows() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_webSalesKey);
    if (raw == null || raw.isEmpty) return <Map<String, Object?>>[];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return <Map<String, Object?>>[];
    return decoded
        .whereType<Map>()
        .map((row) => Map<String, Object?>.from(row))
        .toList();
  }

  Future<void> _writeWebRows(List<Map<String, Object?>> rows) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_webSalesKey, jsonEncode(rows));
  }

  Future<void> addSale(Sale sale) async {
    if (kIsWeb) {
      final rows = await _readWebRows();
      final map = sale.toMap();
      final nextId =
          rows.fold<int>(0, (maxId, row) {
            final id = row['id'];
            return id is num && id.toInt() > maxId ? id.toInt() : maxId;
          }) +
          1;
      map['id'] = nextId;
      rows.insert(0, map);
      await _writeWebRows(rows);
      return;
    }
    final db = await database;
    await db.insert('sales', sale.toMap());
  }

  /// Save the log and updated balance together. Web uses one existing sales
  /// preferences value; Android uses one SQLite transaction.
  Future<PaymentLog> addCustomerPayment({
    required Sale sale,
    required double payment,
    required String paymentDate,
  }) async {
    final cents = (payment * 100).round();
    if (cents <= 0) throw StateError('Payment must be greater than zero.');
    final paymentUuid =
        '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(0x7fffffff)}';
    final paidAt =
        '${paymentDate}T${DateTime.now().toIso8601String().split('T').last}';
    if (kIsWeb) {
      final rows = await _readWebRows();
      final index = rows.indexWhere(
        (r) => r['transaction_uuid'] == sale.transactionUuid,
      );
      if (index < 0) {
        rows.insert(0, {...sale.toMap(), 'id': rows.length + 1});
      }
      final row = rows.firstWhere(
        (r) => r['transaction_uuid'] == sale.transactionUuid,
      );
      final before = ((row['consumer_balance'] as num?) ?? sale.consumerBalance)
          .toDouble();
      if (cents > (before * 100).round())
        throw StateError('Payment exceeds remaining balance.');
      final after = ((before * 100).round() - cents) / 100;
      final paid =
          (((row['amount_paid'] as num?) ?? sale.amountPaid).toDouble() * 100)
                  .round() /
              100 +
          cents / 100;
      final log = PaymentLog(
        paymentUuid: paymentUuid,
        transactionUuid: sale.transactionUuid,
        customerName: sale.customerName,
        amount: cents / 100,
        balanceBefore: before,
        balanceAfter: after,
        paidAt: paidAt,
      );
      final logs = (row['payment_logs'] as List?)?.toList() ?? [];
      logs.add(log.toMap());
      row['payment_logs'] = logs;
      row['amount_paid'] = paid;
      row['consumer_balance'] = after;
      row['payment_date'] = paymentDate;
      row['sync_status'] = row['sync_status'] == 'pending'
          ? 'pending'
          : 'payment_pending';
      await _writeWebRows(rows);
      return log;
    }
    final db = await database;
    late PaymentLog log;
    await db.transaction((txn) async {
      final found = await txn.query(
        'sales',
        where: 'transaction_uuid = ?',
        whereArgs: [sale.transactionUuid],
      );
      if (found.isEmpty) {
        await txn.insert('sales', sale.toMap());
      }
      final rows = await txn.query(
        'sales',
        where: 'transaction_uuid = ?',
        whereArgs: [sale.transactionUuid],
      );
      final row = rows.first;
      final before = (row['consumer_balance'] as num).toDouble();
      if (cents > (before * 100).round())
        throw StateError('Payment exceeds remaining balance.');
      final after = ((before * 100).round() - cents) / 100;
      final paid =
          ((row['amount_paid'] as num).toDouble() * 100).round() / 100 +
          cents / 100;
      log = PaymentLog(
        paymentUuid: paymentUuid,
        transactionUuid: sale.transactionUuid,
        customerName: sale.customerName,
        amount: cents / 100,
        balanceBefore: before,
        balanceAfter: after,
        paidAt: paidAt,
      );
      await txn.insert('customer_payment_logs', log.toMap());
      final count = await txn.update(
        'sales',
        {
          'amount_paid': paid,
          'consumer_balance': after,
          'payment_date': paymentDate,
          'sync_status': row['sync_status'] == 'pending'
              ? 'pending'
              : 'payment_pending',
        },
        where: 'transaction_uuid = ?',
        whereArgs: [sale.transactionUuid],
      );
      if (count != 1) throw StateError('Sale balance was not updated.');
    });
    return log;
  }

  Future<List<PaymentLog>> getPaymentLogs(String saleUuid) async {
    if (kIsWeb) {
      final rows = await _readWebRows();
      final matching = rows.where((r) => r['transaction_uuid'] == saleUuid);
      if (matching.isEmpty) return [];
      final logs = (matching.first['payment_logs'] as List?) ?? [];
      return logs
          .whereType<Map>()
          .map((r) => PaymentLog.fromMap(Map<String, Object?>.from(r)))
          .toList();
    }
    final db = await database;
    return (await db.query(
      'customer_payment_logs',
      where: 'transaction_uuid = ?',
      whereArgs: [saleUuid],
    )).map((r) => PaymentLog.fromMap(r)).toList();
  }

  Future<List<PaymentLog>> getPendingPayments() async {
    if (kIsWeb) {
      final rows = await _readWebRows();
      return [
        for (final row in rows)
          for (final raw in (row['payment_logs'] as List?) ?? [])
            if (raw is Map && raw['sync_status'] == 'pending')
              PaymentLog.fromMap(Map<String, Object?>.from(raw)),
      ];
    }
    final db = await database;
    return (await db.query(
      'customer_payment_logs',
      where: 'sync_status = ?',
      whereArgs: ['pending'],
    )).map((r) => PaymentLog.fromMap(r)).toList();
  }

  Future<void> markPaymentSynced(PaymentLog log, double serverBalance) async {
    if (kIsWeb) {
      final rows = await _readWebRows();
      for (final row in rows) {
        if (row['transaction_uuid'] != log.transactionUuid) continue;
        final logs = (row['payment_logs'] as List?) ?? [];
        for (final entry in logs) {
          if (entry is Map && entry['payment_uuid'] == log.paymentUuid)
            entry['sync_status'] = 'synced';
        }
        final hasPending = logs.any(
          (e) => e is Map && e['sync_status'] == 'pending',
        );
        if (!hasPending && row['sync_status'] != 'pending') {
          row['sync_status'] = 'synced';
          row['consumer_balance'] = serverBalance;
          row['amount_paid'] =
              (((row['total'] as num).toDouble() * 100).round() -
                  (serverBalance * 100).round()) /
              100;
        }
      }
      await _writeWebRows(rows);
      return;
    }
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'customer_payment_logs',
        {'sync_status': 'synced'},
        where: 'payment_uuid = ?',
        whereArgs: [log.paymentUuid],
      );
      final remaining =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              "SELECT COUNT(*) FROM customer_payment_logs WHERE transaction_uuid = ? AND sync_status = 'pending'",
              [log.transactionUuid],
            ),
          ) ??
          0;
      if (remaining == 0) {
        final saleRows = await txn.query(
          'sales',
          where: 'transaction_uuid = ?',
          whereArgs: [log.transactionUuid],
        );
        if (saleRows.isNotEmpty && saleRows.first['sync_status'] != 'pending') {
          final total = (saleRows.first['total'] as num).toDouble();
          await txn.update(
            'sales',
            {
              'sync_status': 'synced',
              'consumer_balance': serverBalance,
              'amount_paid':
                  ((total * 100).round() - (serverBalance * 100).round()) / 100,
            },
            where: 'transaction_uuid = ?',
            whereArgs: [log.transactionUuid],
          );
        }
      }
    });
  }

  /// Import a complete server snapshot without replacing local pending work.
  /// Server IDs are deliberately discarded: local SQLite IDs belong to this device.
  Future<int> importServerSnapshot(
    List<Sale> remoteSales,
    List<PaymentLog> remoteLogs,
  ) async {
    final logsBySale = <String, List<PaymentLog>>{};
    for (final log in remoteLogs) {
      logsBySale.putIfAbsent(log.transactionUuid, () => []).add(log);
    }
    final serverUuids = remoteSales.map((sale) => sale.transactionUuid).toSet();
    if (kIsWeb) {
      final rows = await _readWebRows();
      final byUuid = <String, Map<String, Object?>>{
        for (final row in rows)
          if ((row['transaction_uuid'] ?? '').toString().isNotEmpty)
            row['transaction_uuid'].toString(): row,
      };
      var nextId =
          rows.fold<int>(
            0,
            (m, r) => (r['id'] is num && (r['id'] as num).toInt() > m)
                ? (r['id'] as num).toInt()
                : m,
          ) +
          1;
      for (final sale in remoteSales) {
        if (sale.transactionUuid.isEmpty) continue;
        final current = byUuid[sale.transactionUuid];
        if (current == null) {
          final row = {
            ...sale.toMap(),
            'id': nextId++,
            'sync_status': 'synced',
          };
          rows.add(row);
          byUuid[sale.transactionUuid] = row;
        } else if (current['sync_status'] == 'synced') {
          // Update only server-owned fields; retain the device's local ID.
          final id = current['id'];
          final oldLogs = current['payment_logs'];
          current.addAll(sale.toMap());
          current['id'] = id;
          current['sync_status'] = 'synced';
          if (oldLogs != null) current['payment_logs'] = oldLogs;
        }
        final row = byUuid[sale.transactionUuid]!;
        final existingLogs = <String, Map<String, Object?>>{};
        for (final raw in (row['payment_logs'] as List?) ?? []) {
          if (raw is Map) {
            final log = Map<String, Object?>.from(raw);
            existingLogs[log['payment_uuid'].toString()] = log;
          }
        }
        for (final log in logsBySale[sale.transactionUuid] ?? <PaymentLog>[]) {
          final existing = existingLogs[log.paymentUuid];
          if (existing == null || existing['sync_status'] != 'pending') {
            existingLogs[log.paymentUuid] = {
              ...log.toMap(),
              'sync_status': 'synced',
            };
          }
        }
        row['payment_logs'] = existingLogs.values.toList();
      }
      // A confirmed server snapshot is authoritative for previously synced sales.
      // Archive (never silently destroy) records absent from MySQL.
      // Pending offline sales and payment updates remain untouched.
      final removed = rows
          .where(
            (row) =>
                row['sync_status'] == 'synced' &&
                !serverUuids.contains(
                  (row['transaction_uuid'] ?? '').toString(),
                ),
          )
          .toList();
      if (removed.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        final previous = prefs.getString(_webReconciliationArchiveKey);
        final archive = previous == null
            ? <dynamic>[]
            : jsonDecode(previous) as List<dynamic>;
        final archivedUuids = archive
            .whereType<Map>()
            .map((r) => r['transaction_uuid'].toString())
            .toSet();
        for (final row in removed) {
          if (archivedUuids.add(row['transaction_uuid'].toString())) {
            archive.add({
              ...row,
              'archived_at': DateTime.now().toIso8601String(),
              'archive_reason':
                  'Previously synced sale absent from MySQL snapshot',
            });
          }
        }
        final saved = await prefs.setString(
          _webReconciliationArchiveKey,
          jsonEncode(archive),
        );
        if (!saved)
          throw StateError(
            'Could not preserve removed local records; reconciliation cancelled.',
          );
        rows.removeWhere((row) => removed.contains(row));
      }
      await _writeWebRows(rows);
      return remoteSales.length;
    }
    final db = await database;
    await db.transaction((txn) async {
      await txn.execute('''CREATE TABLE IF NOT EXISTS reconciled_sales_archive (
        transaction_uuid TEXT PRIMARY KEY, archived_json TEXT NOT NULL, archived_at TEXT NOT NULL
      )''');
      for (final sale in remoteSales) {
        if (sale.transactionUuid.isEmpty) continue;
        final existing = await txn.query(
          'sales',
          columns: ['id', 'sync_status'],
          where: 'transaction_uuid = ?',
          whereArgs: [sale.transactionUuid],
          limit: 1,
        );
        final map = sale.toMap()..['sync_status'] = 'synced';
        if (existing.isEmpty) {
          await txn.insert('sales', map);
        } else if (existing.first['sync_status'] == 'synced') {
          await txn.update(
            'sales',
            map,
            where: 'transaction_uuid = ?',
            whereArgs: [sale.transactionUuid],
          );
        }
      }
      // Archive server-missing, previously synced SQLite sales and their logs
      // inside the same transaction, then remove them from active local views.
      final syncedRows = await txn.query(
        'sales',
        where: 'sync_status = ?',
        whereArgs: ['synced'],
      );
      for (final row in syncedRows) {
        final uuid = (row['transaction_uuid'] ?? '').toString();
        if (serverUuids.contains(uuid)) continue;
        final logs = await txn.query(
          'customer_payment_logs',
          where: 'transaction_uuid = ?',
          whereArgs: [uuid],
        );
        await txn.insert('reconciled_sales_archive', {
          'transaction_uuid': uuid,
          'archived_json': jsonEncode({
            'sale': row,
            'payment_logs': logs,
            'archive_reason':
                'Previously synced sale absent from MySQL snapshot',
          }),
          'archived_at': DateTime.now().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.delete(
          'customer_payment_logs',
          where: 'transaction_uuid = ?',
          whereArgs: [uuid],
        );
        await txn.delete(
          'sales',
          where: 'transaction_uuid = ?',
          whereArgs: [uuid],
        );
      }
      for (final log in remoteLogs) {
        final existing = await txn.query(
          'customer_payment_logs',
          columns: ['sync_status'],
          where: 'payment_uuid = ?',
          whereArgs: [log.paymentUuid],
          limit: 1,
        );
        if (existing.isEmpty) {
          await txn.insert(
            'customer_payment_logs',
            log.toMap()..['sync_status'] = 'synced',
          );
        } else if (existing.first['sync_status'] != 'pending') {
          await txn.update(
            'customer_payment_logs',
            log.toMap()..['sync_status'] = 'synced',
            where: 'payment_uuid = ?',
            whereArgs: [log.paymentUuid],
          );
        }
      }
    });
    return remoteSales.length;
  }

  /// Add only missing backup entries; never overwrite existing customer data.
  /// Android commits atomically; Web writes the merged snapshot once.
  Future<Map<String, int>> restoreMissingBackupRecords(
    List<Sale> backupSales,
    List<PaymentLog> backupPayments,
  ) async {
    final saleIds = <String>{};
    for (final sale in backupSales) {
      if (sale.transactionUuid.trim().isEmpty ||
          !saleIds.add(sale.transactionUuid)) {
        throw const FormatException('Missing or duplicate sale ID in backup.');
      }
    }
    final paymentIds = <String>{};
    for (final payment in backupPayments) {
      if (payment.paymentUuid.trim().isEmpty ||
          !paymentIds.add(payment.paymentUuid) ||
          !saleIds.contains(payment.transactionUuid)) {
        throw const FormatException(
          'Invalid payment ID or missing parent sale in backup.',
        );
      }
    }

    if (kIsWeb) {
      final rows = await _readWebRows();
      final existingSales = <String, Map<String, Object?>>{
        for (final row in rows)
          if ((row['transaction_uuid'] ?? '').toString().isNotEmpty)
            row['transaction_uuid'].toString(): row,
      };
      final existingPaymentIds = <String>{};
      for (final row in rows) {
        for (final raw in (row['payment_logs'] as List?) ?? []) {
          if (raw is Map && raw['payment_uuid'] != null) {
            existingPaymentIds.add(raw['payment_uuid'].toString());
          }
        }
      }
      var nextId =
          rows.fold<int>(0, (maxId, row) {
            final id = row['id'];
            return id is num && id.toInt() > maxId ? id.toInt() : maxId;
          }) +
          1;
      var addedSales = 0;
      var addedPayments = 0;
      for (final sale in backupSales) {
        if (existingSales.containsKey(sale.transactionUuid)) continue;
        final row = {...sale.toMap(), 'id': nextId++};
        rows.add(row);
        existingSales[sale.transactionUuid] = row;
        addedSales++;
      }
      for (final payment in backupPayments) {
        if (!existingPaymentIds.add(payment.paymentUuid)) continue;
        final row = existingSales[payment.transactionUuid]!;
        final logs = List<Object?>.from((row['payment_logs'] as List?) ?? []);
        logs.add(payment.toMap());
        row['payment_logs'] = logs;
        addedPayments++;
      }
      if (addedSales > 0 || addedPayments > 0) {
        await _writeWebRows(rows);
      }
      return {'sales': addedSales, 'payments': addedPayments};
    }

    final db = await database;
    var addedSales = 0;
    var addedPayments = 0;
    await db.transaction((txn) async {
      for (final sale in backupSales) {
        final found = await txn.query(
          'sales',
          columns: ['id'],
          where: 'transaction_uuid = ?',
          whereArgs: [sale.transactionUuid],
          limit: 1,
        );
        if (found.isNotEmpty) continue;
        await txn.insert('sales', sale.toMap());
        addedSales++;
      }
      for (final payment in backupPayments) {
        final found = await txn.query(
          'customer_payment_logs',
          columns: ['payment_uuid'],
          where: 'payment_uuid = ?',
          whereArgs: [payment.paymentUuid],
          limit: 1,
        );
        if (found.isNotEmpty) continue;
        await txn.insert('customer_payment_logs', payment.toMap());
        addedPayments++;
      }
    });
    return {'sales': addedSales, 'payments': addedPayments};
  }

  Future<List<Sale>> getSales() async {
    final List<Map<String, Object?>> rows;
    if (kIsWeb) {
      rows = await _readWebRows();
      rows.sort(
        (a, b) => ((b['id'] as num?) ?? 0).compareTo((a['id'] as num?) ?? 0),
      );
    } else {
      final db = await database;
      rows = await db.query('sales', orderBy: 'id DESC');
    }
    // Local-first display: show both pending and synced sales immediately.
    // Server confirmation remains enforced separately by the sync services.
    return rows.map((row) => Sale.fromMap(row)).toList();
  }

  Future<List<Map<String, Object?>>> getPendingRows() async {
    if (kIsWeb) {
      final rows = await _readWebRows();
      return rows.where((row) => row['sync_status'] == 'pending').toList();
    }
    final db = await database;
    return db.query(
      'sales',
      where: 'sync_status = ?',
      whereArgs: ['pending'],
      orderBy: 'id ASC',
      limit: 100,
    );
  }

  Future<void> markSynced(String uuid) async {
    if (kIsWeb) {
      final rows = await _readWebRows();
      for (final row in rows) {
        if (row['transaction_uuid'] == uuid &&
            row['sync_status'] == 'pending') {
          final logs = (row['payment_logs'] as List?) ?? [];
          row['sync_status'] =
              logs.any((e) => e is Map && e['sync_status'] == 'pending')
              ? 'payment_pending'
              : 'synced';
        }
      }
      await _writeWebRows(rows);
      return;
    }
    final db = await database;
    final pending =
        Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COUNT(*) FROM customer_payment_logs WHERE transaction_uuid = ? AND sync_status = 'pending'",
            [uuid],
          ),
        ) ??
        0;
    await db.update(
      'sales',
      {'sync_status': pending > 0 ? 'payment_pending' : 'synced'},
      where: 'transaction_uuid = ? AND sync_status = ?',
      whereArgs: [uuid, 'pending'],
    );
  }
}

class SalesSyncService {
  static const String apiUrl = 'http://192.168.0.96/livestock_api/api';

  static Future<List<Sale>> fetchServerSales() async {
    final response = await http
        .get(
          Uri.parse('$apiUrl/get_sales.php'),
          headers: {'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 15));

    debugPrint('Sales fetch HTTP: ${response.statusCode}');
    debugPrint('Sales fetch response: ${response.body}');

    if (response.statusCode != 200) {
      throw Exception(
        'Failed to fetch server sales: HTTP ${response.statusCode}',
      );
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map || decoded['success'] != true) {
      throw Exception('Server did not return successful sales data.');
    }

    final rawSales = decoded['sales'];

    if (rawSales is! List) {
      throw Exception('Invalid sales list returned by server.');
    }

    return rawSales.whereType<Map>().map((row) {
      final map = Map<String, Object?>.from(row);
      map['id'] = (map['id'] as num).toInt();
      map['sync_status'] = 'synced';

      // The API uses these field names; Sale uses these local names.
      map['product'] = map['product'] ?? map['product_name'];
      map['price'] = map['price'] ?? map['unit_price'];
      map['created_at'] = map['created_at'] ?? map['sold_at'];
      map['consumer_balance'] = map['consumer_balance'] ?? map['balance'] ?? 0;

      return Sale.fromMap(map);
    }).toList();
  }

  /// The snapshot includes both sales and payment history in one response.
  static Future<int> downloadLatestData() async {
    final response = await http
        .get(
          Uri.parse('$apiUrl/get_offline_snapshot.php'),
          headers: {'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200)
      throw StateError('Download failed: HTTP ${response.statusCode}');
    final decoded = jsonDecode(response.body);
    if (decoded is! Map ||
        decoded['success'] != true ||
        decoded['sales'] is! List ||
        decoded['payments'] is! List) {
      throw StateError(
        'Invalid office snapshot. Local records were not changed.',
      );
    }
    final sales = <Sale>[];
    for (final raw in decoded['sales'] as List) {
      if (raw is! Map) throw StateError('Invalid sale in snapshot.');
      final map = Map<String, Object?>.from(raw);
      map['product'] = map['product'] ?? map['product_name'];
      map['price'] = map['price'] ?? map['unit_price'];
      map['created_at'] = map['created_at'] ?? map['sold_at'];
      map['consumer_balance'] = map['consumer_balance'] ?? map['balance'];
      map['sync_status'] = 'synced';
      for (final key in [
        'quantity',
        'price',
        'total',
        'amount_paid',
        'consumer_balance',
      ]) {
        final value = map[key];
        if (value is String) map[key] = double.parse(value);
      }
      sales.add(Sale.fromMap(map));
    }
    final uniqueSaleUuids = sales.map((s) => s.transactionUuid).toSet();
    if (uniqueSaleUuids.length != sales.length ||
        uniqueSaleUuids.any(
          (uuid) => uuid.trim().isEmpty || uuid.startsWith('local-'),
        )) {
      throw StateError(
        'Incomplete or duplicate server transaction IDs. Local records unchanged.',
      );
    }
    final payments = <PaymentLog>[];
    for (final raw in decoded['payments'] as List) {
      if (raw is! Map) throw StateError('Invalid payment in snapshot.');
      payments.add(
        PaymentLog.fromMap(
          Map<String, Object?>.from(raw)..['sync_status'] = 'synced',
        ),
      );
    }
    final count = await LocalDatabase.instance.importServerSnapshot(
      sales,
      payments,
    );
    final prefs = await SharedPreferences.getInstance();
    // Replace the display allowlist only after a validated, successful import.
    // This never deletes or changes the local-only sales or payment logs.
    await prefs.setString(
      'livestock_confirmed_sale_uuids_v1',
      jsonEncode(sales.map((sale) => sale.transactionUuid).toList()),
    );
    await prefs.setString(
      'livestock_last_office_download',
      DateTime.now().toIso8601String(),
    );
    return count;
  }

  static Future<bool> syncPendingSales() async {
    try {
      final rows = await LocalDatabase.instance.getPendingRows();

      if (rows.isEmpty) {
        debugPrint('Sales sync: no pending sales to upload.');
        return true;
      }

      debugPrint('Sales sync: uploading ${rows.length} pending sales.');

      final pendingPayments = await LocalDatabase.instance.getPendingPayments();
      final pendingBySale = <String, double>{};
      for (final payment in pendingPayments) {
        pendingBySale[payment.transactionUuid] =
            (pendingBySale[payment.transactionUuid] ?? 0) + payment.amount;
      }
      final payload = {
        'sales': rows.map((row) {
          // Upload original sale values, not later payments waiting in the queue.
          // Those payments are uploaded separately using their unique payment UUIDs.
          final queued =
              pendingBySale[(row['transaction_uuid'] ?? '').toString()] ?? 0;
          final amountPaid =
              (((row['amount_paid'] as num?) ?? 0).toDouble() - queued)
                  .clamp(0.0, double.infinity)
                  .toDouble();
          final balance =
              ((row['consumer_balance'] as num?) ?? 0).toDouble() + queued;

          final paymentStatus = amountPaid <= 0
              ? 'Unpaid'
              : balance <= 0
              ? 'Paid'
              : 'Partial';

          final createdAt =
              row['created_at'] as String? ?? DateTime.now().toIso8601String();

          return {
            'transaction_uuid': row['transaction_uuid'],
            'customer_name': row['customer_name'],
            'meat_stall_markings': row['meat_stall_markings'],
            'amount_paid': amountPaid,
            'consumer_balance': balance,
            'product_name': row['product'],
            'category': row['category'],
            'quantity': row['quantity'],
            'unit': row['category'] == 'Live Livestock' ? 'head' : 'kg',
            'unit_price': row['price'],
            'payment_status': paymentStatus,
            'sold_at': createdAt,
            'payment_date': row['payment_date'] ?? createdAt.split('T').first,
          };
        }).toList(),
      };

      final response = await http
          .post(
            Uri.parse('$apiUrl/sync_sales.php'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 15));

      debugPrint('Sales sync HTTP: ${response.statusCode}');
      debugPrint('Sales sync response: ${response.body}');

      if (response.statusCode != 200) {
        debugPrint('Sales sync failed: HTTP error.');
        return false;
      }

      final result = jsonDecode(response.body);

      if (result is! Map) {
        debugPrint('Sales sync failed: invalid server response.');
        return false;
      }

      // A POST acknowledgement alone is not enough. Verify each submitted UUID
      // against a fresh committed server snapshot before changing local status.
      if (result['success'] != true) {
        debugPrint('Sales sync: server did not confirm successful batch.');
        return false;
      }
      final acknowledged = <String>{
        for (final item in result['synced'] ?? [])
          if (item is Map && item['transaction_uuid'] is String)
            item['transaction_uuid'] as String,
        for (final id in result['duplicates'] ?? [])
          if (id is String) id,
      };
      final verifyResponse = await http
          .get(
            Uri.parse('$apiUrl/get_offline_snapshot.php'),
            headers: {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 20));
      if (verifyResponse.statusCode != 200) {
        debugPrint(
          'Sales sync: verification unavailable; leaving records pending.',
        );
        return false;
      }
      final verification = jsonDecode(verifyResponse.body);
      if (verification is! Map ||
          verification['success'] != true ||
          verification['sales'] is! List) {
        return false;
      }
      final serverTotals = <String, double>{};
      for (final raw in verification['sales'] as List) {
        if (raw is Map &&
            raw['transaction_uuid'] != null &&
            raw['total'] != null) {
          final amount = double.tryParse(raw['total'].toString());
          if (amount != null)
            serverTotals[raw['transaction_uuid'].toString()] = amount;
        }
      }
      var verifiedCount = 0;
      for (final row in rows) {
        final uuid = (row['transaction_uuid'] ?? '').toString();
        final localTotal = double.tryParse((row['total'] ?? '').toString());
        final serverTotal = serverTotals[uuid];
        if (acknowledged.contains(uuid) &&
            localTotal != null &&
            serverTotal != null &&
            (localTotal - serverTotal).abs() < 0.005) {
          await LocalDatabase.instance.markSynced(uuid);
          verifiedCount++;
        } else {
          debugPrint('Sales sync: $uuid unverified; kept pending for review.');
        }
      }

      final errors = result['errors'];
      if (errors is List && errors.isNotEmpty) {
        debugPrint('Sales sync validation errors: $errors');
      }

      debugPrint(
        'Sales sync finished. Verified: $verifiedCount; '
        'submitted: ${rows.length}.',
      );

      return verifiedCount == rows.length;
    } catch (e, stackTrace) {
      debugPrint('Sales sync exception: $e');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }
}

class PaymentSyncService {
  static Future<void> syncPendingPayments() async {
    final pending = await LocalDatabase.instance.getPendingPayments();
    for (final log in pending) {
      try {
        final response = await http
            .post(
              Uri.parse('${SalesSyncService.apiUrl}/record_payment.php'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'payment_uuid': log.paymentUuid,
                'transaction_uuid': log.transactionUuid,
                'customer_name': log.customerName,
                'amount': log.amount,
                'paid_at': log.paidAt,
                'payment_method': log.method,
              }),
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) {
          debugPrint(
            'Payment ${log.paymentUuid} pending: HTTP ${response.statusCode} ${response.body}',
          );
          continue;
        }
        final result = jsonDecode(response.body);
        if (result is! Map || result['success'] != true) continue;
        // Verify payment UUID and amount in a fresh committed server snapshot.
        // If verification fails, keep the local payment pending for safe retry.
        final verifyResponse = await http
            .get(
              Uri.parse('${SalesSyncService.apiUrl}/get_offline_snapshot.php'),
              headers: {'Accept': 'application/json'},
            )
            .timeout(const Duration(seconds: 20));
        if (verifyResponse.statusCode != 200) continue;
        final snapshot = jsonDecode(verifyResponse.body);
        if (snapshot is! Map ||
            snapshot['success'] != true ||
            snapshot['payments'] is! List ||
            snapshot['sales'] is! List) {
          continue;
        }
        var paymentVerified = false;
        for (final raw in snapshot['payments'] as List) {
          if (raw is! Map) continue;
          final amount = double.tryParse((raw['amount'] ?? '').toString());
          if (raw['payment_uuid']?.toString() == log.paymentUuid &&
              raw['transaction_uuid']?.toString() == log.transactionUuid &&
              amount != null &&
              (amount - log.amount).abs() < 0.005) {
            paymentVerified = true;
            break;
          }
        }
        if (!paymentVerified) {
          debugPrint('Payment ${log.paymentUuid} unverified; kept pending.');
          continue;
        }
        double? serverBalance;
        for (final raw in snapshot['sales'] as List) {
          if (raw is Map &&
              raw['transaction_uuid']?.toString() == log.transactionUuid) {
            serverBalance = double.tryParse(
              (raw['consumer_balance'] ?? raw['balance'] ?? '').toString(),
            );
            break;
          }
        }
        if (serverBalance == null) continue;
        await LocalDatabase.instance.markPaymentSynced(log, serverBalance);
      } catch (e) {
        debugPrint('Payment upload deferred: $e');
      }
    }
  }

  static Future<List<PaymentLog>> fetchHistory(String saleUuid) async {
    final uri = Uri.parse('${SalesSyncService.apiUrl}/get_payment_history.php')
        .replace(queryParameters: {'transaction_uuid': saleUuid});
    final response = await http.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200)
      throw StateError('Payment history HTTP ${response.statusCode}');
    final decoded = jsonDecode(response.body);
    if (decoded is! Map ||
        decoded['success'] != true ||
        decoded['payments'] is! List) {
      throw StateError('Invalid payment history response.');
    }
    return (decoded['payments'] as List)
        .whereType<Map>()
        .map((r) => PaymentLog.fromMap(Map<String, Object?>.from(r)))
        .toList();
  }
}

String peso(double amount) => '₱${amount.toStringAsFixed(2)}';

// UI-only animations. These widgets never access or modify saved records.
class _LivestockEntrance extends StatelessWidget {
  final Widget child;
  final int order;
  const _LivestockEntrance({super.key, required this.child, this.order = 0});

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.of(context).disableAnimations;
    if (reducedMotion) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 280 + (order.clamp(0, 6) * 65)),
      curve: Curves.easeOutCubic,
      builder: (context, value, animatedChild) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - value)),
          child: animatedChild,
        ),
      ),
      child: child,
    );
  }
}

// Presentation-only dropdown entrance. Native Flutter menu behavior is retained
// on Android and Web; this widget never reads or writes business data.
class _LivestockDropdownReveal extends StatelessWidget {
  final Widget child;
  const _LivestockDropdownReveal({required this.child});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
      builder: (context, progress, animatedChild) => Opacity(
        opacity: progress,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - progress)),
          child: animatedChild,
        ),
      ),
      child: child,
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  List<Sale> sales = [];
  bool loading = true;
  int selectedTab = 0;
  bool _sidebarCollapsed = false;
  String customerSearch = "";
  bool showOnlyOutstandingCustomers = false;

  Timer? syncTimer;
  bool _syncInProgress = false;
  String? _lastDownloaded;
  String _syncMessage = 'Local records ready';

  @override
  void initState() {
    super.initState();
    loadSales();

    syncTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      if (mounted) await loadSales();
    });
  }

  @override
  void dispose() {
    syncTimer?.cancel();
    super.dispose();
  }

  Future<void> _refreshLocalSales() async {
    final records = await LocalDatabase.instance.getSales();
    records.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (mounted)
      setState(() {
        sales = records;
        loading = false;
      });
  }

  Future<void> loadSales() async {
    // Never wait for the office network before showing locally saved data.
    try {
      await _refreshLocalSales();
    } catch (e) {
      if (mounted)
        setState(() {
          loading = false;
          _syncMessage = 'Local database error: $e';
        });
      return;
    }
    if (_syncInProgress) return;
    _syncInProgress = true;
    final lastPrefs = await SharedPreferences.getInstance();
    _lastDownloaded = lastPrefs.getString('livestock_last_office_download');
    if (mounted) setState(() => _syncMessage = 'Checking office server...');
    try {
      // Upload sales before their dependent payments, then download the server
      // snapshot. Never delete or replace pending local transactions.
      await SalesSyncService.syncPendingSales();
      await PaymentSyncService.syncPendingPayments();
      final count = await SalesSyncService.downloadLatestData();
      final prefs = await SharedPreferences.getInstance();
      _lastDownloaded = prefs.getString('livestock_last_office_download');
      if (mounted)
        setState(() => _syncMessage = 'Downloaded $count office sales');
    } catch (e) {
      debugPrint('Office sync deferred: $e');
      if (mounted)
        setState(
          () => _syncMessage =
              'Office unavailable — showing locally saved records',
        );
    } finally {
      _syncInProgress = false;
      await _refreshLocalSales();
    }
  }

  Future<void> downloadOfficeData() async {
    if (_syncInProgress) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Synchronization is already running.')),
      );
      return;
    }
    await loadSales();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_syncMessage)));
  }

  double get totalSales => sales.fold(0, (sum, sale) => sum + sale.total);

  int get pendingCount => sales
      .where(
        (sale) =>
            sale.syncStatus == 'pending' ||
            sale.syncStatus == 'payment_pending',
      )
      .length;

  void _showAnimatedSaveSuccess(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        content: Row(
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.7, end: 1),
              duration: const Duration(milliseconds: 340),
              curve: Curves.elasticOut,
              builder: (context, scale, _) => Transform.scale(
                scale: scale,
                child: const Icon(
                  Icons.check_circle_rounded,
                  color: Color(0xFFB7F3C9),
                  size: 26,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
  }

  Future<void> addCustomerPayment(Sale sale) async {
    final amountController = TextEditingController();
    DateTime paymentDate = DateTime.now();
    final formKey = GlobalKey<FormState>();
    final payment = await showDialog<double>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Record payment — ${sale.customerName}'),
          content: Form(
            key: formKey,
            child: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Sale total: ${peso(sale.total)}'),
                    Text('Already paid: ${peso(sale.amountPaid)}'),
                    Text(
                      'Remaining balance: ${peso(sale.consumerBalance)}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: amountController,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Additional payment (₱)',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        final amount = double.tryParse((value ?? '').trim());
                        if (amount == null || amount <= 0) {
                          return 'Enter a payment greater than zero';
                        }
                        if (amount > sale.consumerBalance) {
                          return 'Payment exceeds remaining balance';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_month),
                      label: Text(
                        'Payment date: ${paymentDate.year.toString().padLeft(4, '0')}-${paymentDate.month.toString().padLeft(2, '0')}-${paymentDate.day.toString().padLeft(2, '0')}',
                      ),
                      onPressed: () async {
                        final selected = await showDatePicker(
                          context: dialogContext,
                          initialDate: paymentDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (selected != null) {
                          setDialogState(() => paymentDate = selected);
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'This amount will be added to the customer’s previous payments.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(
                    dialogContext,
                    double.parse(amountController.text.trim()),
                  );
                }
              },
              child: const Text('Save Payment'),
            ),
          ],
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    amountController.dispose();
    if (payment == null) return;

    try {
      final date =
          '${paymentDate.year.toString().padLeft(4, '0')}-${paymentDate.month.toString().padLeft(2, '0')}-${paymentDate.day.toString().padLeft(2, '0')}';
      final savedLog = await LocalDatabase.instance.addCustomerPayment(
        sale: sale,
        payment: payment,
        paymentDate: date,
      );
      final confirmed = (await LocalDatabase.instance.getPaymentLogs(
        sale.transactionUuid,
      )).any((log) => log.paymentUuid == savedLog.paymentUuid);
      if (!confirmed) throw StateError('Payment log verification failed.');
      await loadSales();
      if (mounted) {
        await CustomerReceipts.offerCollectionReceipt(context, savedLog);
      }
      if (mounted) {
        _showAnimatedSaveSuccess(
          'Payment recorded. New balance: ${peso((sale.consumerBalance - payment).clamp(0.0, double.infinity).toDouble())}. Saved locally; synchronization will retry automatically.',
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not save payment: $e')));
      }
    }
  }

  Future<void> showPaymentHistory(Sale sale) async {
    final local = await LocalDatabase.instance.getPaymentLogs(
      sale.transactionUuid,
    );
    var history = <PaymentLog>[...local];
    var serverAvailable = true;
    try {
      final remote = await PaymentSyncService.fetchHistory(
        sale.transactionUuid,
      );
      final byId = <String, PaymentLog>{
        for (final p in remote) p.paymentUuid: p,
      };
      for (final p in local) {
        if (p.syncStatus == 'pending' || !byId.containsKey(p.paymentUuid))
          byId[p.paymentUuid] = p;
      }
      history = byId.values.toList();
    } catch (_) {
      serverAvailable = false;
    }
    history.sort((a, b) => b.paidAt.compareTo(a.paidAt));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Payment history — ${sale.customerName}'),
        content: SizedBox(
          width: 550,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!serverAvailable)
                const Text('Offline: showing locally saved payment logs only.'),
              if (history.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'No additional payment logs recorded yet. Initial sale payment is not included.',
                  ),
                ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final log in history)
                      ListTile(
                        title: Text('${peso(log.amount)}  •  ${log.method}'),
                        subtitle: Text(
                          '${log.paidAt}\nBefore: ${peso(log.balanceBefore)}  After: ${peso(log.balanceAfter)}',
                        ),
                        isThreeLine: true,
                        trailing: IconButton(
                          tooltip: 'Print collection receipt',
                          icon: const Icon(Icons.receipt_long_outlined),
                          onPressed: () =>
                              ThermalReceipts.chooseCollection(context, log),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  // Customer groups are computed from existing sales. No database migration.
  Widget _customerRecordsView() {
    final grouped = <String, List<Sale>>{};
    for (final sale in sales) {
      final name = sale.customerName.trim().isEmpty
          ? 'Unnamed customer'
          : sale.customerName.trim();
      final key = name.toLowerCase();
      grouped.putIfAbsent(key, () => <Sale>[]).add(sale);
    }
    final keys = grouped.keys.where((key) {
      final records = grouped[key]!;
      final search = customerSearch.trim().toLowerCase();
      final matches =
          search.isEmpty ||
          key.contains(search) ||
          records.any(
            (sale) => sale.meatStallMarkings.toLowerCase().contains(search),
          );
      final balance = records.fold<double>(
        0,
        (sum, sale) => sum + sale.consumerBalance,
      );
      return matches && (!showOnlyOutstandingCustomers || balance > 0);
    }).toList()..sort();

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 100),
      children: [
        Text(
          'Customer Records',
          style: Theme.of(context).textTheme.headlineMedium
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text(
          'Search customers, view purchases, and record payments or transactions.',
        ),
        const SizedBox(height: 16),
        TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            labelText: 'Search customer or meat stall markings',
            border: OutlineInputBorder(),
          ),
          onChanged: (value) => setState(() => customerSearch = value),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show customers with outstanding balances only'),
          value: showOnlyOutstandingCustomers,
          onChanged: (value) =>
              setState(() => showOnlyOutstandingCustomers = value ?? false),
        ),
        Text(
          '${keys.length} customers found',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        if (keys.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('No matching customers found.'),
          ),
        for (final key in keys)
          _LivestockEntrance(
            key: ValueKey<String>(key),
            order: keys.indexOf(key).clamp(0, 6),
            child: _customerGroupCard(grouped[key]!),
          ),
      ],
    );
  }

  Widget _customerGroupCard(List<Sale> records) {
    final first = records.first;
    final name = first.customerName.trim().isEmpty
        ? 'Unnamed customer'
        : first.customerName.trim();
    final total = records.fold<double>(0, (sum, sale) => sum + sale.total);
    final paid = records.fold<double>(0, (sum, sale) => sum + sale.amountPaid);
    final balance = records.fold<double>(
      0,
      (sum, sale) => sum + sale.consumerBalance,
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 20,
              runSpacing: 8,
              children: [
                _recordValue('Transactions', '${records.length}'),
                _recordValue('Total purchases', peso(total)),
                _recordValue('Total paid', peso(paid)),
                _recordValue(
                  'Outstanding balance',
                  peso(balance),
                  emphasize: true,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => addSale(
                    existingCustomer: name,
                    existingMarkings: first.meatStallMarkings,
                  ),
                  icon: const Icon(Icons.add_shopping_cart),
                  label: const Text('Add Transaction'),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => CustomerCollectionHistoryPage(
                        customerName: name,
                        records: records,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.history),
                  label: const Text('Collection History'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Transactions by meat type',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            for (final type in const [
              'Pork',
              'Beef',
              'Chicken',
              'Other Products',
            ])
              _customerMeatSection(records, type),
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Purchase history and payments'),
              subtitle: Text('${records.length} separate transactions'),
              children: [
                for (final sale in records)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${sale.product} • ${peso(sale.total)}'),
                    subtitle: Text(
                      '${sale.createdAt}\nPaid: ${peso(sale.amountPaid)}  •  Balance: ${peso(sale.consumerBalance)}',
                    ),
                    isThreeLine: true,
                    trailing: Wrap(
                      spacing: 4,
                      children: [
                        IconButton(
                          tooltip: 'Print sales receipt',
                          icon: const Icon(Icons.receipt_long_outlined),
                          onPressed: () =>
                              ThermalReceipts.chooseSale(context, sale),
                        ),
                        IconButton(
                          tooltip: 'Payment history',
                          icon: const Icon(Icons.history),
                          onPressed: () => showPaymentHistory(sale),
                        ),
                        IconButton(
                          tooltip: 'Add payment',
                          icon: const Icon(Icons.payments_outlined),
                          onPressed: sale.consumerBalance > 0
                              ? () => addCustomerPayment(sale)
                              : null,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // Read-only grouping. Historical product values are never rewritten.
  String _meatTypeOf(String product) {
    final value = product.trim().toLowerCase();
    if (value.contains('pork') ||
        value.contains('pig') ||
        value.contains('swine') ||
        value.contains('hog'))
      return 'Pork';
    if (value.contains('beef') ||
        value.contains('cow') ||
        value.contains('cattle'))
      return 'Beef';
    if (value.contains('chicken') || value.contains('poultry'))
      return 'Chicken';
    return 'Other Products';
  }

  Widget _customerMeatSection(List<Sale> records, String type) {
    final matching = records
        .where((sale) => _meatTypeOf(sale.product) == type)
        .toList();
    if (matching.isEmpty) return const SizedBox.shrink();
    final total = matching.fold<double>(0, (sum, sale) => sum + sale.total);
    final paid = matching.fold<double>(0, (sum, sale) => sum + sale.amountPaid);
    final balance = matching.fold<double>(
      0,
      (sum, sale) => sum + sale.consumerBalance,
    );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text('$type (${matching.length})'),
      subtitle: Text(
        'Sales: ${peso(total)}  •  Paid: ${peso(paid)}  •  Balance: ${peso(balance)}',
      ),
      children: [
        for (final sale in matching)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${sale.product} • ${peso(sale.total)}'),
            subtitle: Text(
              '${sale.createdAt}\nWeight: ${sale.quantity.toStringAsFixed(2)} kg  •  Price/kg: ${peso(sale.price)}\nPaid: ${peso(sale.amountPaid)}  •  Balance: ${peso(sale.consumerBalance)}',
            ),
            isThreeLine: true,
            trailing: Wrap(
              spacing: 4,
              children: [
                IconButton(
                  tooltip: 'Print sales receipt',
                  icon: const Icon(Icons.receipt_long_outlined),
                  onPressed: () => ThermalReceipts.chooseSale(context, sale),
                ),
                IconButton(
                  tooltip: 'Payment history',
                  icon: const Icon(Icons.history),
                  onPressed: () => showPaymentHistory(sale),
                ),
                IconButton(
                  tooltip: 'Add payment',
                  icon: const Icon(Icons.payments_outlined),
                  onPressed: sale.consumerBalance > 0
                      ? () => addCustomerPayment(sale)
                      : null,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _recordValue(String label, String value, {bool emphasize = false}) {
    return SizedBox(
      width: 190,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontWeight: emphasize ? FontWeight.bold : FontWeight.w500,
              fontSize: emphasize ? 17 : 14,
              color: emphasize ? const Color(0xFF176B45) : null,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> addSale({
    String? existingCustomer,
    String? existingMarkings,
  }) async {
    final customerController = TextEditingController(
      text: existingCustomer ?? "",
    );
    final markingsController = TextEditingController(
      text: existingMarkings ?? "",
    );
    final productController = TextEditingController(text: 'Pork');
    final quantityController = TextEditingController();
    final priceController = TextEditingController();
    final amountPaidController = TextEditingController(text: '0');
    String category = 'Processed Meat';
    DateTime paymentDate = DateTime.now();
    String receiptTerm = '7 days';
    DateTime customDueDate = DateTime.now().add(const Duration(days: 7));
    final formKey = GlobalKey<FormState>();
    final oldEntries = <List<TextEditingController>>[];
    final retiredEntries = <List<TextEditingController>>[];
    double oldTotal() => oldEntries.fold<double>(
      0,
      (sum, row) => sum + (double.tryParse(row[2].text) ?? 0),
    );

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Record Customer / Meat Sale'),
          content: SizedBox(
            width: 460,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: customerController,
                      decoration: const InputDecoration(
                        labelText: 'Customer name',
                      ),
                      validator: (v) => v == null || v.trim().isEmpty
                          ? 'Enter customer name'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: markingsController,
                      decoration: const InputDecoration(
                        labelText: 'Meat stall markings',
                        hintText: 'e.g. stall / carcass / batch mark',
                      ),
                    ),
                    const SizedBox(height: 12),
                    _LivestockDropdownReveal(
                      child: DropdownButtonFormField<String>(
                        initialValue: 'Pork',
                        decoration: const InputDecoration(
                          labelText: 'Product / Meat Type',
                        ),
                        items: const [
                          DropdownMenuItem(value: 'Pork', child: Text('Pork')),
                          DropdownMenuItem(value: 'Beef', child: Text('Beef')),
                          DropdownMenuItem(
                            value: 'Chicken',
                            child: Text('Chicken'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) productController.text = value;
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    _LivestockDropdownReveal(
                      child: DropdownButtonFormField<String>(
                        initialValue: category,
                        decoration: const InputDecoration(
                          labelText: 'Category',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'Live Livestock',
                            child: Text('Live Livestock'),
                          ),
                          DropdownMenuItem(
                            value: 'Processed Meat',
                            child: Text('Processed Meat'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setDialogState(() => category = v);
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: quantityController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Live weight (kg)',
                      ),
                      onChanged: (_) => setDialogState(() {}),
                      validator: (v) {
                        final n = double.tryParse(v ?? '');
                        return n == null || n <= 0
                            ? 'Enter a quantity greater than zero'
                            : null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: priceController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Price per kilo (₱)',
                      ),
                      onChanged: (_) => setDialogState(() {}),
                      validator: (v) {
                        final n = double.tryParse(v ?? '');
                        return n == null || n < 0
                            ? 'Enter a valid price'
                            : null;
                      },
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Old Balance Breakdown (test preview)',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const Text(
                      'Note: All old balance entries will be added to the new transaction total. Enter each historical debt only once. Payments will reduce the combined balance.',
                    ),
                    for (final row in oldEntries)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            children: [
                              TextFormField(
                                controller: row[0],
                                decoration: const InputDecoration(
                                  labelText: 'Original date (YYYY-MM-DD)',
                                ),
                              ),
                              TextFormField(
                                controller: row[1],
                                decoration: const InputDecoration(
                                  labelText: 'Description / reference',
                                ),
                              ),
                              TextFormField(
                                controller: row[2],
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Old outstanding amount',
                                ),
                                onChanged: (_) => setDialogState(() {}),
                              ),
                              TextButton(
                                onPressed: () => setDialogState(() {
                                  oldEntries.remove(row);
                                  retiredEntries.add(row);
                                }),
                                child: const Text('Remove draft entry'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => setDialogState(
                        () => oldEntries.add([
                          TextEditingController(),
                          TextEditingController(),
                          TextEditingController(),
                        ]),
                      ),
                      icon: const Icon(Icons.add),
                      label: const Text('Add Old Balance Entry'),
                    ),
                    Text(
                      'Total old balance: PHP ${oldTotal().toStringAsFixed(2)}',
                    ),
                    if (oldEntries.isNotEmpty) ...[
                      Text(
                        'Combined payable: PHP ${((double.tryParse(quantityController.text) ?? 0) * (double.tryParse(priceController.text) ?? 0) + oldTotal()).toStringAsFixed(2)}',
                      ),
                      Text(
                        'Combined remaining: PHP ${((double.tryParse(quantityController.text) ?? 0) * (double.tryParse(priceController.text) ?? 0) + oldTotal() - (double.tryParse(amountPaidController.text) ?? 0)).toStringAsFixed(2)}',
                      ),
                      const Text(
                        'Preview only: saving is disabled while old balance entries are present, until database and sync support is ready.',
                      ),
                    ],
                    TextFormField(
                      controller: amountPaidController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Amount paid by customer (₱)',
                      ),
                      onChanged: (_) => setDialogState(() {}),
                      validator: (v) {
                        final paid = double.tryParse(v ?? '');
                        if (paid == null || paid < 0) {
                          return 'Enter a valid payment amount';
                        }
                        final qty =
                            double.tryParse(quantityController.text.trim()) ??
                            0;
                        final unitPrice =
                            double.tryParse(priceController.text.trim()) ?? 0;
                        if (paid > qty * unitPrice) {
                          return 'Payment cannot exceed the sale total';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.calendar_month),
                        label: Text(
                          'Payment date: ${paymentDate.year.toString().padLeft(4, '0')}-${paymentDate.month.toString().padLeft(2, '0')}-${paymentDate.day.toString().padLeft(2, '0')}',
                        ),
                        onPressed: () async {
                          final selected = await showDatePicker(
                            context: context,
                            initialDate: paymentDate,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                          );
                          if (selected != null) {
                            setDialogState(() => paymentDate = selected);
                          }
                        },
                      ),
                    ),
                    // Additive receipt terms, stored separately from sales data.
                    const SizedBox(height: 12),
                    _LivestockDropdownReveal(
                      child: DropdownButtonFormField<String>(
                        initialValue: receiptTerm,
                        decoration: const InputDecoration(
                          labelText: 'Payment due date',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: '7 days',
                            child: Text('7 days'),
                          ),
                          DropdownMenuItem(
                            value: '15 days',
                            child: Text('15 days'),
                          ),
                          DropdownMenuItem(
                            value: '30 days',
                            child: Text('30 days'),
                          ),
                          DropdownMenuItem(
                            value: 'Custom',
                            child: Text('Custom date'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) setDialogState(() => receiptTerm = v);
                        },
                      ),
                    ),
                    if (receiptTerm == 'Custom')
                      OutlinedButton.icon(
                        icon: const Icon(Icons.event),
                        label: Text(
                          'Due: ${DateFormat('yyyy-MM-dd').format(customDueDate)}',
                        ),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: customDueDate,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                          );
                          if (picked != null)
                            setDialogState(() => customDueDate = picked);
                        },
                      ),
                    const SizedBox(height: 12),
                    Builder(
                      builder: (context) {
                        final qty =
                            double.tryParse(quantityController.text.trim()) ??
                            0;
                        final unitPrice =
                            double.tryParse(priceController.text.trim()) ?? 0;
                        final paid =
                            double.tryParse(amountPaidController.text.trim()) ??
                            0;
                        final computedTotal = qty * unitPrice;
                        final computedBalance = (computedTotal - paid).clamp(
                          0.0,
                          double.infinity,
                        );
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0F6F2),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Computed total: ₱${computedTotal.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text('Amount paid: ₱${paid.toStringAsFixed(2)}'),
                              const SizedBox(height: 6),
                              Text(
                                'Balance of consumer: ₱${computedBalance.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Total = live weight × price per kilo. Balance = total − amount paid.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: oldEntries.isNotEmpty
                  ? null
                  : () {
                      if (formKey.currentState!.validate()) {
                        Navigator.pop(dialogContext, true);
                      }
                    },
              child: const Text('Save Sale'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      try {
        final quantity = double.parse(quantityController.text.trim());
        final price = double.parse(priceController.text.trim());
        final amountPaid = double.parse(amountPaidController.text.trim());
        final total = quantity * price;
        if (amountPaid > total) {
          throw StateError('Amount paid cannot exceed the total sale amount.');
        }
        final balance = total - amountPaid;

        final sale = Sale(
          transactionUuid:
              '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(0x7fffffff)}',
          customerName: customerController.text.trim(),
          meatStallMarkings: markingsController.text.trim(),
          amountPaid: amountPaid,
          consumerBalance: balance,
          product: productController.text.trim(),
          category: category,
          quantity: quantity,
          price: price,
          total: total,
          createdAt: DateTime.now().toIso8601String(),
          paymentDate:
              '${paymentDate.year.toString().padLeft(4, '0')}-${paymentDate.month.toString().padLeft(2, '0')}-${paymentDate.day.toString().padLeft(2, '0')}',
        );

        await LocalDatabase.instance.addSale(sale);
        // Receipt metadata failure cannot roll back an already saved sale.
        try {
          final baseDate = DateTime.tryParse(sale.createdAt) ?? DateTime.now();
          final due = receiptTerm == 'Custom'
              ? customDueDate
              : baseDate.add(
                  Duration(
                    days: receiptTerm == '7 days'
                        ? 7
                        : receiptTerm == '15 days'
                        ? 15
                        : 30,
                  ),
                );
          await CustomerReceipts.saveDueDate(sale.transactionUuid, due);
        } catch (receiptError) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Sale saved; receipt due date could not be saved: $receiptError',
                ),
              ),
            );
          }
        }
        await loadSales();

        if (mounted) {
          _showAnimatedSaveSuccess(
            'Customer has been recorded successfully. Sale saved on this device; pending sync.',
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('Could not save sale: $e')));
        }
      }
    }

    // showDialog can complete before its reverse transition has finished.
    // Keep controllers alive until the dialog's TextFormFields are unmounted.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    customerController.dispose();
    markingsController.dispose();
    productController.dispose();
    quantityController.dispose();
    priceController.dispose();
    amountPaidController.dispose();
    for (final row in [...oldEntries, ...retiredEntries]) {
      for (final controller in row) {
        controller.dispose();
      }
    }
  }

  Widget statCard(String title, String value, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 28, color: Colors.green.shade800),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  // Navigation-only redesign: all existing tab indexes and callbacks are retained.
  Widget _menuItem({
    required int index,
    required IconData icon,
    required String title,
    required bool compact,
    required VoidCallback onTap,
  }) {
    final selected = selectedTab == index;
    const foreground = Color(0xFFE7EAF2);
    const muted = Color(0xFF9AA4B8);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12, vertical: 3),
      child: Material(
        color: selected ? const Color(0xFF293C56) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: Tooltip(
          message: compact ? title : '',
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: SizedBox(
              height: 46,
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (!compact) const SizedBox(width: 14),
                  Icon(
                    icon,
                    size: 22,
                    color: selected ? const Color(0xFF77D9B1) : muted,
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 13),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected ? Colors.white : foreground,
                        ),
                      ),
                    ),
                    if (selected)
                      Container(
                        width: 4,
                        height: 22,
                        decoration: BoxDecoration(
                          color: const Color(0xFF77D9B1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    const SizedBox(width: 10),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sidebar({required bool compact, required VoidCallback closeDrawer}) {
    final menu = <(int, IconData, String)>[
      (0, Icons.dashboard_outlined, 'Dashboard'),
      (1, Icons.people_alt_outlined, 'Customer Records'),
      (2, Icons.point_of_sale_outlined, 'Meat Stall Sales'),
      (3, Icons.inventory_2_outlined, 'Inventory'),
      (4, Icons.assessment_outlined, 'Reports'),
      (5, Icons.sync_outlined, 'Sync & Database'),
      (6, Icons.calendar_month_outlined, 'Daily Sales & Collections'),
      (7, Icons.admin_panel_settings_outlined, 'Administrator'),
      (8, Icons.history, 'Old Customer Balances'),
    ];

    // Switch width atomically with compact children. Animating the width while
    // rendering expanded labels causes RenderFlex overflow during collapse.
    return Container(
      width: compact ? 76 : 264,
      constraints: const BoxConstraints(minWidth: 0),
      decoration: const BoxDecoration(
        color: Color(0xFF171C29),
        border: Border(right: BorderSide(color: Color(0xFF30384A))),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 12 : 12,
                12,
                compact ? 12 : 8,
                12,
              ),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (!compact) ...[
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'MEAT LIVESTOCK',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'Sales & Inventory',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Color(0xFF9AA4B8),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      tooltip: 'Collapse sidebar',
                      onPressed: () => setState(() => _sidebarCollapsed = true),
                      icon: const Icon(
                        Icons.chevron_left,
                        color: Color(0xFFBAC4D4),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (compact)
              IconButton(
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                tooltip: 'Expand sidebar',
                onPressed: () => setState(() => _sidebarCollapsed = false),
                icon: const Icon(
                  Icons.keyboard_double_arrow_right,
                  color: Color(0xFFBAC4D4),
                ),
              ),
            const Divider(color: Color(0xFF30384A), height: 1),
            Expanded(
              child: ListView(
                primary: false,
                shrinkWrap: false,
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                children: [
                  if (!compact)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(24, 0, 12, 10),
                      child: Text(
                        'WORKSPACE',
                        style: TextStyle(
                          color: Color(0xFF7E8AA0),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ),
                  ...menu.map(
                    (item) => _menuItem(
                      index: item.$1,
                      icon: item.$2,
                      title: item.$3,
                      compact: compact,
                      onTap: () {
                        setState(() => selectedTab = item.$1);
                        closeDrawer();
                      },
                    ),
                  ),
                ],
              ),
            ),
            const Divider(color: Color(0xFF30384A), height: 1),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 8 : 12,
                vertical: 8,
              ),
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 8 : 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF232D3C),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: compact
                    ? Tooltip(
                        message: '$pendingCount pending sync • Works offline',
                        child: const Icon(
                          Icons.cloud_sync_outlined,
                          color: Color(0xFF77D9B1),
                        ),
                      )
                    : Row(
                        children: [
                          const Icon(
                            Icons.cloud_sync_outlined,
                            color: Color(0xFF77D9B1),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$pendingCount pending sync',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                const Text(
                                  'Works offline',
                                  style: TextStyle(
                                    color: Color(0xFF9AA4B8),
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Retained for future dashboard use; no existing UI is removed.
  // ignore: unused_element
  Widget _statCard(String title, String value, IconData icon) {
    return Card(
      elevation: 0,
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: const Color(0xFFE9F5EE),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, size: 25, color: const Color(0xFF176B45)),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: const TextStyle(color: Colors.grey, fontSize: 13),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  Widget _salesTable({required bool customerView}) {
    if (sales.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(28),
          child: Column(
            children: [
              Icon(Icons.receipt_long_outlined, size: 42, color: Colors.grey),
              SizedBox(height: 10),
              Text('No customer sales recorded yet.'),
              SizedBox(height: 4),
              Text(
                'No sales are available to display.',
                style: TextStyle(color: Colors.grey),
              ),
            ],
          ),
        ),
      );
    }

    // Responsive cards avoid clipping the balance column on smaller screens.
    return Column(
      children: sales
          .map(
            (sale) => Card(
              margin: const EdgeInsets.only(bottom: 12),
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Text(
                          sale.customerName.isEmpty
                              ? 'Unnamed customer'
                              : sale.customerName,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        Chip(
                          label: Text(
                            sale.consumerBalance <= 0 ? 'PAID' : 'BALANCE DUE',
                          ),
                          backgroundColor: sale.consumerBalance <= 0
                              ? const Color(0xFFD8F0E1)
                              : const Color(0xFFFFE8C2),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 20,
                      runSpacing: 14,
                      children: [
                        _recordValue(
                          'MEAT STALL MARKINGS',
                          sale.meatStallMarkings.isEmpty
                              ? '—'
                              : sale.meatStallMarkings,
                        ),
                        _recordValue(
                          'LIVE WEIGHT (KG)',
                          sale.quantity.toStringAsFixed(2),
                        ),
                        _recordValue('PRICE PER KILO', peso(sale.price)),
                        _recordValue('TOTAL', peso(sale.total)),
                        _recordValue('PAYMENT DATE', sale.paymentDate),
                        _recordValue('AMOUNT PAID', peso(sale.amountPaid)),
                        _recordValue(
                          'BALANCE OF CONSUMER',
                          peso(sale.consumerBalance),
                          emphasize: true,
                        ),
                        _recordValue(
                          'SYNC STATUS',
                          sale.syncStatus == 'payment_pending'
                              ? 'Payment update pending'
                              : (sale.syncStatus == 'pending'
                                    ? 'Pending'
                                    : 'Synced'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: sale.consumerBalance > 0
                            ? () => addCustomerPayment(sale)
                            : null,
                        icon: const Icon(Icons.payments_outlined),
                        label: Text(
                          sale.consumerBalance > 0
                              ? 'Add Customer Payment'
                              : 'Fully Paid',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  // Meat Stall Sales only: group cards in memory without modifying any sale.
  Widget _groupedMeatStallSales() {
    if (sales.isEmpty) return _salesTable(customerView: false);
    final grouped = <String, List<Sale>>{};
    for (final sale in sales) {
      final name = sale.customerName.trim();
      // Keep genuinely unnamed transactions separate to avoid combining
      // unrelated customers with missing names.
      final key = name.isEmpty
          ? 'unnamed:${sale.transactionUuid}'
          : 'customer:${name.toLowerCase()}';
      grouped.putIfAbsent(key, () => <Sale>[]).add(sale);
    }
    return Column(
      children: [
        for (final entry in grouped.entries)
          _LivestockEntrance(
            key: ValueKey<String>('meat-stall-${entry.key}'),
            child: Builder(
              builder: (context) {
                final records = entry.value;
                final first = records.first;
                final name = first.customerName.trim().isEmpty
                    ? 'Unnamed customer'
                    : first.customerName.trim();
                final total = records.fold<double>(
                  0,
                  (sum, s) => sum + s.total,
                );
                final paid = records.fold<double>(
                  0,
                  (sum, s) => sum + s.amountPaid,
                );
                final balance = records.fold<double>(
                  0,
                  (sum, s) => sum + s.consumerBalance,
                );
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  elevation: 0,
                  clipBehavior: Clip.antiAlias,
                  child: ExpansionTile(
                    key: PageStorageKey<String>(
                      'meat-stall-group-${entry.key}',
                    ),
                    initiallyExpanded: false,
                    leading: const Icon(Icons.person_outline),
                    title: Text(
                      name,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 18,
                        runSpacing: 8,
                        children: [
                          _recordValue('TRANSACTIONS', '${records.length}'),
                          _recordValue('TOTAL SALES', peso(total)),
                          _recordValue('AMOUNT PAID', peso(paid)),
                          _recordValue(
                            'BALANCE',
                            peso(balance),
                            emphasize: true,
                          ),
                        ],
                      ),
                    ),
                    children: [
                      for (final sale in records)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF4F7F5),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${sale.product} • ${sale.createdAt}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                // Layout-only: consistent columns and indentation at every width.
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    final width = constraints.maxWidth;
                                    final columns = width >= 1000
                                        ? 5
                                        : width >= 680
                                        ? 3
                                        : width >= 420
                                        ? 2
                                        : 1;
                                    const gap = 16.0;
                                    final cellWidth =
                                        (width - gap * (columns - 1)) / columns;
                                    return Wrap(
                                      spacing: gap,
                                      runSpacing: 18,
                                      children: [
                                        SizedBox(
                                          width: cellWidth,
                                          child: _recordValue(
                                            'MEAT STALL MARKINGS',
                                            sale.meatStallMarkings.isEmpty
                                                ? '—'
                                                : sale.meatStallMarkings,
                                          ),
                                        ),
                                        SizedBox(
                                          width: cellWidth,
                                          child: _recordValue(
                                            'LIVE WEIGHT (KG)',
                                            sale.quantity.toStringAsFixed(2),
                                          ),
                                        ),
                                        SizedBox(
                                          width: cellWidth,
                                          child: _recordValue(
                                            'PRICE PER KILO',
                                            peso(sale.price),
                                          ),
                                        ),
                                        SizedBox(
                                          width: cellWidth,
                                          child: _recordValue(
                                            'TOTAL',
                                            peso(sale.total),
                                          ),
                                        ),
                                        SizedBox(
                                          width: cellWidth,
                                          child: _recordValue(
                                            'PAYMENT DATE',
                                            sale.paymentDate,
                                          ),
                                        ),
                                        SizedBox(
                                          width: cellWidth,
                                          child: _recordValue(
                                            'AMOUNT PAID',
                                            peso(sale.amountPaid),
                                          ),
                                        ),
                                        SizedBox(
                                          width: cellWidth,
                                          child: _recordValue(
                                            'BALANCE OF CONSUMER',
                                            peso(sale.consumerBalance),
                                            emphasize: true,
                                          ),
                                        ),
                                        SizedBox(
                                          width: cellWidth,
                                          child: _recordValue(
                                            'SYNC STATUS',
                                            sale.syncStatus == 'payment_pending'
                                                ? 'Payment update pending'
                                                : sale.syncStatus == 'pending'
                                                ? 'Pending'
                                                : 'Synced',
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 16),
                                const Divider(height: 1),
                                const SizedBox(height: 12),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Wrap(
                                    alignment: WrapAlignment.end,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 10,
                                    runSpacing: 8,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: () =>
                                            ThermalReceipts.chooseSale(
                                              context,
                                              sale,
                                            ),
                                        icon: const Icon(
                                          Icons.receipt_long_outlined,
                                        ),
                                        label: const Text(
                                          'Print Sales Receipt',
                                        ),
                                      ),
                                      FilledButton.icon(
                                        onPressed: sale.consumerBalance > 0
                                            ? () => addCustomerPayment(sale)
                                            : null,
                                        icon: const Icon(
                                          Icons.payments_outlined,
                                        ),
                                        label: Text(
                                          sale.consumerBalance > 0
                                              ? 'Add Customer Payment'
                                              : 'Fully Paid',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _dashboardContent() {
    final outstanding = sales.fold<double>(
      0,
      (sum, sale) => sum + sale.consumerBalance,
    );
    final collected = sales.fold<double>(
      0,
      (sum, sale) => sum + sale.amountPaid,
    );
    // Read-only reconciliation: never alter historical payments or balances.
    final mismatchedSales = sales
        .where(
          (sale) =>
              ((sale.total - sale.amountPaid - sale.consumerBalance) * 100)
                  .round() !=
              0,
        )
        .toList();
    final reconciliationDifference = totalSales - collected - outstanding;
    final byMeat = <String, double>{
      'Pork': 0,
      'Beef': 0,
      'Chicken': 0,
      'Other': 0,
    };
    for (final sale in sales) {
      final product = sale.product.toLowerCase();
      final key =
          (product.contains('pork') ||
              product.contains('pig') ||
              product.contains('hog') ||
              product.contains('swine'))
          ? 'Pork'
          : (product.contains('beef') ||
                product.contains('cow') ||
                product.contains('cattle'))
          ? 'Beef'
          : (product.contains('chicken') || product.contains('poultry'))
          ? 'Chicken'
          : 'Other';
      byMeat[key] = (byMeat[key] ?? 0) + sale.total;
    }
    const green = Color(0xFF176B45);
    return LayoutBuilder(
      builder: (context, size) {
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Dashboard',
              style: TextStyle(
                fontSize: 29,
                fontWeight: FontWeight.w800,
                color: Color(0xFF1B2B24),
              ),
            ),
            const SizedBox(height: 16),
            if (mismatchedSales.isNotEmpty) ...[
              const SizedBox(height: 14),
              Card(
                child: ExpansionTile(
                  leading: const Icon(
                    Icons.warning_amber_outlined,
                    color: Color(0xFFB66A20),
                  ),
                  title: Text(
                    'Sales reconciliation: ${mismatchedSales.length} transaction(s) need review',
                  ),
                  subtitle: Text(
                    'Sales minus collected minus outstanding: ${peso(reconciliationDifference)}. Read-only; no records are changed.',
                  ),
                  children: [
                    for (final sale in mismatchedSales)
                      ListTile(
                        isThreeLine: true,
                        title: Text(
                          sale.customerName.trim().isEmpty
                              ? 'Unnamed customer'
                              : sale.customerName,
                        ),
                        subtitle: Text(
                          'Date: ${sale.createdAt}  •  ${sale.product}\n'
                          'Sale: ${peso(sale.total)}  •  Paid: ${peso(sale.amountPaid)}  •  Balance: ${peso(sale.consumerBalance)}\n'
                          'Transaction: ${sale.transactionUuid}',
                        ),
                        trailing: Text(
                          peso(
                            sale.total - sale.amountPaid - sale.consumerBalance,
                          ),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF143F32),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 14,
                runSpacing: 14,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'OPERATIONS STATUS',
                        style: TextStyle(
                          color: Color(0xFFB8D7C9),
                          fontSize: 11,
                          letterSpacing: 1.1,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '$pendingCount pending synchronization',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Your existing offline-first sync remains unchanged.',
                        style: TextStyle(
                          color: Color(0xFFCADBD3),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  FilledButton.icon(
                    onPressed: () => setState(() => selectedTab = 5),
                    icon: const Icon(Icons.sync),
                    label: const Text('Sync & Database'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: green,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE4EBE7)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Sales by meat type',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    'Share of total recorded sales',
                    style: TextStyle(color: Color(0xFF728077), fontSize: 12),
                  ),
                  const SizedBox(height: 18),
                  for (final entry in byMeat.entries)
                    if (entry.value > 0) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.key,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            peso(entry.value),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(
                          begin: 0,
                          end: totalSales <= 0
                              ? 0
                              : (entry.value / totalSales).clamp(0.0, 1.0),
                        ),
                        duration: MediaQuery.of(context).disableAnimations
                            ? Duration.zero
                            : const Duration(milliseconds: 850),
                        curve: Curves.easeOutCubic,
                        builder: (context, progress, _) => ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 9,
                            backgroundColor: const Color(0xFFEDF2EF),
                            valueColor: AlwaysStoppedAnimation<Color>(
                              entry.key == 'Pork'
                                  ? green
                                  : entry.key == 'Beef'
                                  ? const Color(0xFF337E9E)
                                  : entry.key == 'Chicken'
                                  ? const Color(0xFFDAA34D)
                                  : const Color(0xFF8B84AD),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 15),
                    ],
                  if (totalSales == 0) const Text('No sales recorded yet.'),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Recent customer sales',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1B2B24),
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => setState(() => selectedTab = 2),
                  icon: const Icon(Icons.arrow_forward),
                  label: const Text('View all'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _salesTable(customerView: false),
            const SizedBox(height: 90),
          ],
        );
      },
    );
  }

  Widget _placeholderPage(String title, IconData icon, String description) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.headlineMedium
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(description),
        const SizedBox(height: 24),
        Card(
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: [
                Icon(icon, size: 48, color: const Color(0xFF176B45)),
                const SizedBox(height: 12),
                Text(
                  '$title section',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text(
                  'This menu is ready in the dashboard layout. Its full data-entry and management features still need to be connected.',
                  textAlign: TextAlign.center,
                ),
                if (selectedTab == 4) ...[
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.center,
                    child: FilledButton.icon(
                      onPressed: () => setState(() => selectedTab = 2),
                      icon: const Icon(Icons.table_chart),
                      label: const Text('View sales records'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _currentPage() {
    switch (selectedTab) {
      case 0:
        return _dashboardContent();
      case 1:
        return _customerRecordsView();
      case 2:
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              'Meat Stall Sales',
              style: Theme.of(context).textTheme.headlineMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Live weight, price per kilo, total, and consumer balance.',
            ),
            const SizedBox(height: 20),
            _groupedMeatStallSales(),
            const SizedBox(height: 90),
          ],
        );
      case 3:
        return _placeholderPage(
          'Inventory',
          Icons.inventory_2_outlined,
          'Inventory management for livestock and processed meat.',
        );
      case 4:
        return const LivestockReportsPage();
      case 6:
        return const DailySalesCollectionsPage();
      case 7:
        return const LivestockAdministratorPage();
      case 8:
        return const OldCustomerBalancesPage();
      default:
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              'Office Data Synchronization',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            const Text(
              'Download office sales and payment history before leaving. Your Android device keeps them in SQLite for offline use.',
            ),
            const SizedBox(height: 16),
            Text(_syncMessage),
            const SizedBox(height: 8),
            Text(
              'Last successful download: ${_lastDownloaded ?? 'Not yet downloaded in this session'}',
            ),
            Text('Sales awaiting synchronization: $pendingCount'),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _syncInProgress ? null : downloadOfficeData,
              icon: const Icon(Icons.cloud_download_outlined),
              label: const Text('Download Latest Data / Sync Now'),
            ),
            const SizedBox(height: 12),
            const Text(
              'Only office-network access can reach 192.168.0.96. Offline changes remain on this device until the next successful synchronization.',
            ),
            const SizedBox(height: 20),
            BackupRestorePanel(onRestored: _refreshLocalSales),
          ],
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 900;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/images/livestock_logo.png',
              width: 38,
              height: 38,
              fit: BoxFit.contain,
            ),
            const SizedBox(width: 12),
            const Flexible(
              child: Text(
                'Meat Livestock Management',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      drawer: wide
          ? null
          : Drawer(
              width: MediaQuery.sizeOf(context).width < 300
                  ? MediaQuery.sizeOf(context).width * 0.9
                  : 280,
              child: _sidebar(
                compact: false,
                closeDrawer: () => Navigator.of(context).pop(),
              ),
            ),
      // Keep New Sale on Dashboard only. In particular, do not show it on
      // Sync & Database or Daily Sales & Collections.
      floatingActionButton: selectedTab != 0
          ? null
          : FloatingActionButton.extended(
              onPressed: addSale,
              icon: const Icon(Icons.add_shopping_cart),
              label: const Text('New Sale'),
            ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Row(
              children: [
                if (wide)
                  _sidebar(compact: _sidebarCollapsed, closeDrawer: () {}),
                if (wide) const VerticalDivider(width: 1, thickness: 1),
                Expanded(
                  child: Container(
                    color: const Color(0xFFF4F7F5),
                    child: RefreshIndicator(
                      onRefresh: loadSales,
                      child: AnimatedSwitcher(
                        duration: MediaQuery.of(context).disableAnimations
                            ? Duration.zero
                            : const Duration(milliseconds: 260),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0.025, 0),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: KeyedSubtree(
                          key: ValueKey<int>(selectedTab),
                          child: _currentPage(),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

// Customer collection viewer: local, read-only, no database or sync mutations.
class CustomerCollectionHistoryPage extends StatefulWidget {
  final String customerName;
  final List<Sale> records;
  const CustomerCollectionHistoryPage({
    super.key,
    required this.customerName,
    required this.records,
  });

  @override
  State<CustomerCollectionHistoryPage> createState() =>
      _CustomerCollectionHistoryPageState();
}

class _CustomerCollectionRow {
  final Sale sale;
  final String date, method;
  final double amount;
  final bool inferredDate;
  const _CustomerCollectionRow(
    this.sale,
    this.date,
    this.method,
    this.amount, {
    this.inferredDate = false,
  });
}

class _CustomerCollectionHistoryPageState
    extends State<CustomerCollectionHistoryPage> {
  final _money = NumberFormat.currency(locale: 'en_PH', symbol: '₱');
  final _dateFormat = DateFormat('yyyy-MM-dd');
  // Refresh purchases from the local store, including sales entered after this page was opened.
  List<Sale> _customerSales = [];
  List<_CustomerCollectionRow> _rows = [];
  bool _loading = true;
  String? _error;
  String _type = 'All meat types';
  DateTime? _from, _to;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _meatType(String product) {
    final value = product.trim().toLowerCase();
    if (value.contains('pork') ||
        value.contains('pig') ||
        value.contains('swine') ||
        value.contains('hog'))
      return 'Pork';
    if (value.contains('beef') ||
        value.contains('cow') ||
        value.contains('cattle'))
      return 'Beef';
    if (value.contains('chicken') || value.contains('poultry'))
      return 'Chicken';
    return 'Other Products';
  }

  DateTime? _parseDate(String value) =>
      value.length < 10 ? null : DateTime.tryParse(value.substring(0, 10));

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Always query the current local records rather than a navigation-time snapshot.
      // This applies to every customer, including newly added customers and sales.
      final customerKey = widget.customerName.trim().toLowerCase();
      final customerSales = (await LocalDatabase.instance.getSales()).where((
        sale,
      ) {
        final name = sale.customerName.trim().isEmpty
            ? 'Unnamed customer'
            : sale.customerName.trim();
        return name.toLowerCase() == customerKey;
      }).toList();
      customerSales.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final rows = <_CustomerCollectionRow>[];
      for (final sale in customerSales) {
        final logs = await LocalDatabase.instance.getPaymentLogs(
          sale.transactionUuid,
        );
        final loggedAmount = logs.fold<double>(
          0,
          (sum, log) => sum + log.amount,
        );
        // amountPaid already includes logged payments. Do not count them twice.
        final initial = sale.amountPaid - loggedAmount;
        if (initial > 0.005) {
          rows.add(
            _CustomerCollectionRow(
              sale,
              sale.createdAt,
              'Initial payment (date inferred)',
              initial,
              inferredDate: true,
            ),
          );
        }
        for (final log in logs) {
          rows.add(
            _CustomerCollectionRow(sale, log.paidAt, log.method, log.amount),
          );
        }
      }
      rows.sort((a, b) => b.date.compareTo(a.date));
      if (mounted)
        setState(() {
          _customerSales = customerSales;
          _rows = rows;
          _loading = false;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          _loading = false;
          _error = e.toString();
        });
    }
  }

  List<_CustomerCollectionRow> get _filtered => _rows.where((row) {
    if (_type != 'All meat types' && _meatType(row.sale.product) != _type)
      return false;
    final date = _parseDate(row.date);
    if (_from != null && (date == null || date.isBefore(_from!))) return false;
    if (_to != null && (date == null || date.isAfter(_to!))) return false;
    return true;
  }).toList();

  // Purchases are separate from collections. Include unpaid sales as well.
  // The date range here filters PURCHASE dates, not payment dates.
  List<Sale> get _filteredPurchases {
    final matches = _customerSales.where((sale) {
      if (_type != 'All meat types' && _meatType(sale.product) != _type) {
        return false;
      }
      final date = _parseDate(sale.createdAt);
      if (_from != null && (date == null || date.isBefore(_from!))) {
        return false;
      }
      if (_to != null && (date == null || date.isAfter(_to!))) {
        return false;
      }
      return true;
    }).toList();
    matches.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return matches;
  }

  Future<void> _chooseDate({required bool start}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: (start ? _from : _to) ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() {
        if (start) {
          _from = picked;
        } else {
          _to = picked;
        }
      });
    }
  }

  Future<void> _print() async {
    final rows = _filtered;
    final purchases = _filteredPurchases;
    final collected = rows.fold<double>(0, (sum, row) => sum + row.amount);
    final purchaseTotal = purchases.fold<double>(
      0,
      (sum, sale) => sum + sale.total,
    );
    final purchasePaid = purchases.fold<double>(
      0,
      (sum, sale) => sum + sale.amountPaid,
    );
    final balance = purchases.fold<double>(
      0,
      (sum, sale) => sum + sale.consumerBalance,
    );
    final document = pw.Document();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (context) => [
          pw.Text(
            'Customer Transactions and Collection History',
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Text('Customer: ${widget.customerName}'),
          pw.Text('Meat type: $_type'),
          pw.Text(
            'Date range: ${_from == null ? "Any" : _dateFormat.format(_from!)} to ${_to == null ? "Any" : _dateFormat.format(_to!)}',
          ),
          pw.Text(
            'Purchase dates and payment dates are filtered independently.',
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Purchase Transactions (including unpaid)',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.TableHelper.fromTextArray(
            headers: [
              'Purchase date',
              'Product',
              'Transaction',
              'Sale total',
              'Paid to date',
              'Balance',
            ],
            data: purchases
                .map(
                  (sale) => [
                    sale.createdAt,
                    sale.product,
                    sale.transactionUuid,
                    sale.total.toStringAsFixed(2),
                    sale.amountPaid.toStringAsFixed(2),
                    sale.consumerBalance.toStringAsFixed(2),
                  ],
                )
                .toList(),
            cellStyle: const pw.TextStyle(fontSize: 7),
            headerStyle: pw.TextStyle(
              fontSize: 7,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 7),
          pw.Text(
            'Purchases: PHP ${purchaseTotal.toStringAsFixed(2)}  |  Paid to date: PHP ${purchasePaid.toStringAsFixed(2)}  |  Balance: PHP ${balance.toStringAsFixed(2)}',
          ),
          pw.SizedBox(height: 16),
          pw.Text(
            'Collection Payment Entries',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.TableHelper.fromTextArray(
            headers: [
              'Payment date',
              'Product',
              'Transaction',
              'Method',
              'Collected',
            ],
            data: rows
                .map(
                  (row) => [
                    row.date,
                    row.sale.product,
                    row.sale.transactionUuid,
                    row.method,
                    row.amount.toStringAsFixed(2),
                  ],
                )
                .toList(),
            cellStyle: const pw.TextStyle(fontSize: 7),
            headerStyle: pw.TextStyle(
              fontSize: 7,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Collections in selected payment-date range: PHP ${collected.toStringAsFixed(2)}',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Balances are current saved balances, not historical balances for the selected date range. Initial payment dates may be inferred. No data is modified by this report.',
            style: const pw.TextStyle(fontSize: 8),
          ),
        ],
      ),
    );
    await Printing.layoutPdf(onLayout: (_) async => document.save());
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    final purchases = _filteredPurchases;
    final collected = rows.fold<double>(0, (sum, row) => sum + row.amount);
    final purchaseTotal = purchases.fold<double>(
      0,
      (sum, sale) => sum + sale.total,
    );
    final purchasePaid = purchases.fold<double>(
      0,
      (sum, sale) => sum + sale.amountPaid,
    );
    final balance = purchases.fold<double>(
      0,
      (sum, sale) => sum + sale.consumerBalance,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text('Collections — ${widget.customerName}'),
        actions: [
          IconButton(
            tooltip: 'Refresh local history',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Print transactions and collections',
            onPressed: _loading || _error != null ? null : _print,
            icon: const Icon(Icons.print_outlined),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(child: Text('Unable to read collection history: $_error'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'All customer purchases and payment collections, shown separately.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Offline: uses locally saved records. Initial sale payments may have inferred dates.',
                ),
                const SizedBox(height: 16),
                _LivestockDropdownReveal(
                  child: DropdownButtonFormField<String>(
                    initialValue: _type,
                    decoration: const InputDecoration(
                      labelText: 'Meat type',
                      border: OutlineInputBorder(),
                    ),
                    items:
                        const [
                              'All meat types',
                              'Pork',
                              'Beef',
                              'Chicken',
                              'Other Products',
                            ]
                            .map(
                              (type) => DropdownMenuItem(
                                value: type,
                                child: Text(type),
                              ),
                            )
                            .toList(),
                    onChanged: (value) =>
                        setState(() => _type = value ?? 'All meat types'),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _chooseDate(start: true),
                      icon: const Icon(Icons.event),
                      label: Text(
                        _from == null
                            ? 'From date'
                            : _dateFormat.format(_from!),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _chooseDate(start: false),
                      icon: const Icon(Icons.event),
                      label: Text(
                        _to == null ? 'To date' : _dateFormat.format(_to!),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _from = null;
                        _to = null;
                        _type = 'All meat types';
                      }),
                      child: const Text('Clear filters'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Date filters use purchase dates for transactions and payment dates for collections.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 18),
                Text(
                  '1. Purchase Transactions & Outstanding Balances',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Wrap(
                      spacing: 24,
                      runSpacing: 12,
                      children: [
                        _summaryValue(
                          'Purchases',
                          _money.format(purchaseTotal),
                        ),
                        _summaryValue(
                          'Paid to date',
                          _money.format(purchasePaid),
                        ),
                        _summaryValue('Outstanding', _money.format(balance)),
                        _summaryValue('Transactions', '${purchases.length}'),
                      ],
                    ),
                  ),
                ),
                if (purchases.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'No purchase transactions match these filters.',
                    ),
                  ),
                for (final sale in purchases)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        sale.consumerBalance > 0
                            ? Icons.pending_actions_outlined
                            : Icons.check_circle_outline,
                        color: sale.consumerBalance > 0
                            ? Colors.orange.shade800
                            : Colors.green.shade700,
                      ),
                      title: Text(
                        '${sale.product}  •  ${_money.format(sale.total)}',
                      ),
                      subtitle: Text(
                        'Purchase: ${sale.createdAt}\n'
                        'Paid to date: ${_money.format(sale.amountPaid)}  •  Balance: ${_money.format(sale.consumerBalance)}\n'
                        'Ref: ${sale.transactionUuid}',
                      ),
                      isThreeLine: true,
                      trailing: Text(
                        sale.consumerBalance > 0 ? 'Balance due' : 'Paid',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                const SizedBox(height: 22),
                Text(
                  '2. Collection Payment Entries',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total collected (filtered)',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          _money.format(collected),
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        Text('${rows.length} collection entries'),
                      ],
                    ),
                  ),
                ),
                if (rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'No collections match these filters. Unpaid purchases remain visible above.',
                    ),
                  ),
                for (final row in rows)
                  Card(
                    child: ListTile(
                      title: Text(
                        '${_money.format(row.amount)}  •  ${row.sale.product}',
                      ),
                      subtitle: Text(
                        '${row.date}${row.inferredDate ? " (inferred date)" : ""}\n'
                        '${row.method}  •  Ref: ${row.sale.transactionUuid}',
                      ),
                      isThreeLine: true,
                    ),
                  ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _print,
                  icon: const Icon(Icons.print),
                  label: const Text('Print / Save PDF'),
                ),
              ],
            ),
    );
  }

  Widget _summaryValue(String label, String value) => SizedBox(
    width: 175,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Colors.black54),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
      ],
    ),
  );
}
