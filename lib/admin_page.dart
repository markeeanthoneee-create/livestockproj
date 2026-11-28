import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'main.dart' show SalesSyncService;

/// Administrator credentials are never stored on the device.
class LivestockAdministratorPage extends StatefulWidget {
  const LivestockAdministratorPage({super.key});
  @override
  State<LivestockAdministratorPage> createState() =>
      _LivestockAdministratorPageState();
}

class _LivestockAdministratorPageState
    extends State<LivestockAdministratorPage> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  String? _token;
  String? _adminName;
  bool _busy = false;
  String _message = '';
  List<Map<String, dynamic>> _sales = [];
  List<Map<String, dynamic>> _users = [];
  int? _currentAdminId;
  final _search = TextEditingController();
  String _statusFilter = 'All';

  double _number(Object? value) =>
      double.tryParse(value?.toString() ?? '') ?? 0;
  bool _voided(Map<String, dynamic> sale) =>
      sale['is_void'] == true || sale['is_void'].toString() == '1';
  String _cash(Object? value) => '₱${_number(value).toStringAsFixed(2)}';

  Future<Map<String, dynamic>> _request(
    String action, [
    Map<String, dynamic> fields = const {},
  ]) async {
    final response = await http
        .post(
          Uri.parse('${SalesSyncService.apiUrl}/admin_api.php'),
          headers: {
            'Content-Type': 'application/json',
            if (_token != null) 'Authorization': 'Bearer $_token',
          },
          body: jsonEncode({'action': action, ...fields}),
        )
        .timeout(const Duration(seconds: 20));
    dynamic data;
    try {
      data = jsonDecode(response.body);
    } on FormatException {
      throw StateError(
        'The administrator server returned an invalid response (HTTP ${response.statusCode}).',
      );
    }
    if (data is! Map) throw StateError('Unexpected server response');
    final result = Map<String, dynamic>.from(data);
    if (response.statusCode != 200 || result['success'] != true) {
      if (response.statusCode == 401 && action != 'login') {
        if (mounted) {
          setState(() {
            _token = null;
            _adminName = null;
            _sales = [];
            _users = [];
            _currentAdminId = null;
          });
        }
      }
      throw StateError(
        (result['message'] ?? 'HTTP ${response.statusCode}').toString(),
      );
    }
    return result;
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      await task();
    } catch (error) {
      if (mounted) {
        setState(
          () => _message = error.toString().replaceFirst('Bad state: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final result = await _request('list');
    final items = result['sales'];
    if (items is! List) {
      throw StateError('Server response is missing its sales list.');
    }
    if (mounted) {
      setState(
        () => _sales = items
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(),
      );
    }
  }

  Future<void> _login() => _run(() async {
    if (_username.text.trim().isEmpty || _password.text.isEmpty) {
      throw StateError('Enter your administrator username and password.');
    }
    final result = await _request('login', {
      'username': _username.text.trim(),
      'password': _password.text,
    });
    _password.clear();
    if (result['token'] is! String || (result['token'] as String).isEmpty) {
      throw StateError(
        'The server did not return a valid administrator session.',
      );
    }
    if (mounted) {
      setState(() {
        _token = result['token'] as String;
        _adminName = (result['username'] ?? _username.text.trim()).toString();
      });
    }
    await _refresh();
    await _refreshUsers();
  });

  Future<void> _logout() => _run(() async {
    try {
      await _request('logout');
    } finally {
      if (mounted) {
        setState(() {
          _token = null;
          _adminName = null;
          _sales = [];
          _users = [];
          _currentAdminId = null;
          _password.clear();
        });
      }
    }
  });

  Future<void> _refreshUsers() async {
    final result = await _request('users_list');
    final items = result['users'];
    if (items is! List) {
      throw StateError('Server response is missing the administrator list.');
    }
    if (mounted) {
      setState(() {
        _users = items
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
        _currentAdminId = int.tryParse(result['current_admin_id'].toString());
      });
    }
  }

  Future<void> _accountDialog({Map<String, dynamic>? user}) async {
    final name = TextEditingController();
    final password = TextEditingController();
    final confirm = TextEditingController();
    String? error;
    bool hidden = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: Text(
              user == null
                  ? 'Create administrator'
                  : 'Reset password: ${user['username']}',
            ),
            content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (user == null)
                      TextField(
                        controller: name,
                        decoration: const InputDecoration(
                          labelText: 'Username (3-80 characters)',
                        ),
                      ),
                    TextField(
                      controller: password,
                      obscureText: hidden,
                      decoration: InputDecoration(
                        labelText: 'New password (12+ characters)',
                        suffixIcon: IconButton(
                          onPressed: () => update(() => hidden = !hidden),
                          icon: Icon(
                            hidden ? Icons.visibility : Icons.visibility_off,
                          ),
                        ),
                      ),
                    ),
                    TextField(
                      controller: confirm,
                      obscureText: hidden,
                      decoration: const InputDecoration(
                        labelText: 'Confirm password',
                      ),
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          error!,
                          style: TextStyle(
                            color: Theme.of(ctx).colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final n = name.text.trim();
                  if (user == null &&
                      !RegExp(r'^[A-Za-z0-9_.-]{3,80}$').hasMatch(n)) {
                    update(
                      () => error = 'Username must be 3-80 letters, numbers, dots, underscores or hyphens.',
                    );
                    return;
                  }
                  if (password.text.length < 12 || password.text.length > 256) {
                    update(() => error = 'Password must be 12-256 characters.');
                    return;
                  }
                  if (password.text != confirm.text) {
                    update(() => error = 'Passwords do not match.');
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(user == null ? 'Create account' : 'Reset password'),
              ),
            ],
          ),
        ),
      );
      if (accepted != true || !mounted) return;
      await _run(() async {
        final result = await _request(
          user == null ? 'users_create' : 'users_reset_password',
          {
            if (user == null)
              'username': name.text.trim()
            else
              'user_id': user['id'],
            'password': password.text,
          },
        );
        if (result['self_changed'] == true) {
          if (mounted) {
            setState(() {
              _token = null;
              _adminName = null;
              _sales = [];
              _users = [];
              _currentAdminId = null;
            });
          }
        } else {
          await _refreshUsers();
        }
        if (mounted) {
          setState(
            () => _message = result['self_changed'] == true
                ? 'Your password was changed. Please sign in again.'
                : (result['message'] ?? 'Account updated').toString(),
          );
        }
      });
    } finally {
      name.dispose();
      password.dispose();
      confirm.dispose();
    }
  }

  Future<void> _toggleUser(Map<String, dynamic> user) async {
    final enabled = user['active'].toString() == '1' || user['active'] == true;
    final verb = enabled ? 'Deactivate' : 'Activate';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$verb administrator'),
        content: Text(
          '$verb ${user['username']}?${enabled ? ' Their active sessions will be revoked.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(verb),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      final result = await _request('users_set_active', {
        'user_id': user['id'],
        'active': !enabled,
      });
      await _refreshUsers();
      if (mounted) {
        setState(
          () => _message = (result['message'] ?? 'Account updated').toString(),
        );
      }
    });
  }

  Widget _usersPanel() => _adminSurface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Icon(Icons.manage_accounts_rounded, color: _coral, size: 27),
            Text(
              'Administrator User Management',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _run(_refreshUsers),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh users'),
            ),
            FilledButton.icon(
              onPressed: _busy ? null : () => _accountDialog(),
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Add administrator'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          'These accounts have full administrator access. Staff roles are not enabled in this version.',
        ),
        const SizedBox(height: 12),
        if (_users.isEmpty) const Text('No accounts loaded.'),
        for (final user in _users)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF9F8FA),
                borderRadius: BorderRadius.circular(12),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final narrow = constraints.maxWidth < 570;
                  final details = Row(
                    children: [
                      Icon(
                        user['active'].toString() == '1' ||
                                user['active'] == true
                            ? Icons.verified_user_outlined
                            : Icons.person_off_outlined,
                        color: _coral,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${user['username']}${user['id'].toString() == _currentAdminId.toString() ? ' (you)' : ''}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${user['active'].toString() == '1' || user['active'] == true ? 'Active' : 'Inactive'} • Created ${user['created_at']}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF777781),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                  final actions = Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _accountDialog(user: user),
                        child: const Text('Reset password'),
                      ),
                      TextButton(
                        onPressed:
                            _busy ||
                                user['id'].toString() ==
                                    _currentAdminId.toString()
                            ? null
                            : () => _toggleUser(user),
                        child: Text(
                          user['active'].toString() == '1' ||
                                  user['active'] == true
                              ? 'Deactivate'
                              : 'Activate',
                        ),
                      ),
                    ],
                  );
                  return narrow
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            details,
                            const SizedBox(height: 5),
                            actions,
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(child: details),
                            const SizedBox(width: 8),
                            actions,
                          ],
                        );
                },
              ),
            ),
          ),
      ],
    ),
  );

  Future<void> _edit(
    Map<String, dynamic> sale, {
    required bool voidSale,
  }) async {
    final customer = TextEditingController(
      text: sale['customer_name'].toString(),
    );
    final stall = TextEditingController(
      text: sale['meat_stall_markings'].toString(),
    );
    final product = TextEditingController(
      text: sale['product_name'].toString(),
    );
    final quantity = TextEditingController(text: sale['quantity'].toString());
    final price = TextEditingController(text: sale['unit_price'].toString());
    final reason = TextEditingController();
    var category = sale['category'].toString();
    if (category != 'Live Livestock' && category != 'Processed Meat') {
      category = 'Processed Meat';
    }
    String? validationError;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, updateDialog) => AlertDialog(
            title: Text(voidSale ? 'Void transaction' : 'Edit transaction'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Transaction: ${sale['transaction_uuid']}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    if (voidSale)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          'This sale will be excluded from reports after devices download the latest office data. Payment history remains in the audit database.',
                        ),
                      ),
                    if (!voidSale) ...[
                      TextField(
                        controller: customer,
                        decoration: const InputDecoration(
                          labelText: 'Customer',
                        ),
                      ),
                      TextField(
                        controller: stall,
                        decoration: const InputDecoration(
                          labelText: 'Meat stall markings',
                        ),
                      ),
                      TextField(
                        controller: product,
                        decoration: const InputDecoration(labelText: 'Product'),
                      ),
                      DropdownButtonFormField<String>(
                        initialValue: category,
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
                        onChanged: (value) {
                          if (value != null) {
                            updateDialog(() => category = value);
                          }
                        },
                        decoration: const InputDecoration(
                          labelText: 'Category',
                        ),
                      ),
                      TextField(
                        controller: quantity,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Quantity',
                        ),
                      ),
                      TextField(
                        controller: price,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Unit price',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Previously collected: ₱${sale['amount_paid']} (cannot be reduced by this form)',
                      ),
                    ],
                    TextField(
                      controller: reason,
                      maxLength: 500,
                      maxLines: 2,
                      onChanged: (_) =>
                          updateDialog(() => validationError = null),
                      decoration: const InputDecoration(
                        labelText: 'Reason (required, 5+ characters)',
                      ),
                    ),
                    if (validationError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          validationError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final explanation = reason.text.trim();
                  String? error;
                  if (explanation.length < 5) {
                    error = 'Enter a reason of at least 5 characters.';
                  }
                  if (!voidSale) {
                    final qty = double.tryParse(quantity.text.trim());
                    final unit = double.tryParse(price.text.trim());
                    if (customer.text.trim().isEmpty ||
                        product.text.trim().isEmpty) {
                      error = 'Customer and product are required.';
                    } else if (qty == null ||
                        !qty.isFinite ||
                        qty <= 0 ||
                        unit == null ||
                        !unit.isFinite ||
                        unit < 0) {
                      error = 'Enter a valid quantity greater than zero and a nonnegative unit price.';
                    } else if (qty * unit + 0.005 <
                        _number(sale['amount_paid'])) {
                      error = 'The new sale total cannot be less than the amount already collected.';
                    }
                  }
                  if (error != null) {
                    updateDialog(() => validationError = error);
                    return;
                  }
                  Navigator.pop(context, true);
                },
                child: Text(voidSale ? 'Confirm void' : 'Save changes'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      if (voidSale) {
        final confirmationText = TextEditingController();
        try {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => StatefulBuilder(
              builder: (dialogContext, updateConfirmation) => AlertDialog(
                title: const Text('Final confirmation: Void transaction'),
                content: SizedBox(
                  width: 440,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Customer: ${sale['customer_name']}'),
                        Text('Transaction: ${sale['transaction_uuid']}'),
                        Text('Total: ${_cash(sale['total'])}'),
                        Text('Already paid: ${_cash(sale['amount_paid'])}'),
                        const SizedBox(height: 12),
                        const Text(
                          'Voiding marks this sale as cancelled on the server. It does not refund payments or restore inventory. Devices must download the latest data to reflect the change.',
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Type YES, VOID THIS TRANSACTION to continue:',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        TextField(
                          controller: confirmationText,
                          autofocus: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          onChanged: (_) => updateConfirmation(() {}),
                          decoration: const InputDecoration(
                            hintText: 'YES, VOID THIS TRANSACTION',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed:
                        confirmationText.text.trim() ==
                            'YES, VOID THIS TRANSACTION'
                        ? () => Navigator.pop(dialogContext, true)
                        : null,
                    child: const Text('Void transaction'),
                  ),
                ],
              ),
            ),
          );
          if (proceed != true || !mounted) return;
        } finally {
          confirmationText.dispose();
        }
      }
      await _run(() async {
        final fields = <String, dynamic>{
          'transaction_uuid': sale['transaction_uuid'],
          'revision': sale['revision'],
          'reason': reason.text.trim(),
          if (!voidSale) ...{
            'customer_name': customer.text.trim(),
            'meat_stall_markings': stall.text.trim(),
            'product_name': product.text.trim(),
            'category': category,
            'quantity': double.tryParse(quantity.text),
            'unit_price': double.tryParse(price.text),
          },
        };
        await _request(voidSale ? 'void' : 'update', fields);
        await _refresh();
        if (mounted) {
          setState(
            () => _message = 'Saved on server. Download Latest Data on each device to update local reports.',
          );
        }
      });
    } finally {
      customer.dispose();
      stall.dispose();
      product.dispose();
      quantity.dispose();
      price.dispose();
      reason.dispose();
    }
  }

  Future<void> _audit(Map<String, dynamic> sale) async {
    await _run(() async {
      final result = await _request('audit', {
        'transaction_uuid': sale['transaction_uuid'],
      });
      if (!mounted) return;
      final history = (result['history'] as List).cast<Map>();
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Administrator audit history'),
          content: SizedBox(
            width: 500,
            height: 350,
            child: history.isEmpty
                ? const Text('No changes recorded yet.')
                : ListView(
                    children: [
                      for (final item in history)
                        ListTile(
                          title: Text(
                            '${item['action']} • ${item['username']}',
                          ),
                          subtitle: Text(
                            '${item['created_at']}\n${item['reason']}',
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
    });
  }

  static const _coral = Color(0xFFFF4B2B);
  static const _pink = Color(0xFFFF416C);
  static const _ink = Color(0xFF303039);

  Widget _adminSurface({required Widget child}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.055),
          blurRadius: 20,
          offset: const Offset(0, 7),
        ),
      ],
    ),
    child: child,
  );

  Widget _metric(String label, String value, IconData icon) => LayoutBuilder(
    builder: (context, constraints) => _adminSurface(
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _coral.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: _coral, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF777781),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                    color: _ink,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  // Flutter-native adaptation of the supplied Montserrat / coral CSS login.
  Widget _styledLogin() {
    const coral = Color(0xFFFF4B2B);
    const pink = Color(0xFFFF416C);
    const ink = Color(0xFF303039);
    InputDecoration fieldDecoration(String hint, IconData icon) =>
        InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: Color(0xFF777781), fontSize: 14),
          prefixIcon: Icon(icon, color: const Color(0xFF777781), size: 20),
          filled: true,
          fillColor: const Color(0xFFF1F1F3),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 17,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: coral, width: 1.5),
          ),
        );

    Widget loginForm() => SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(
            Icons.admin_panel_settings_rounded,
            color: coral,
            size: 44,
          ),
          const SizedBox(height: 12),
          const Text(
            'Administrator Sign In',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.w800,
              color: ink,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 9),
          const Text(
            'Secure access to livestock management',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF777781), fontSize: 13),
          ),
          const SizedBox(height: 28),
          TextField(
            controller: _username,
            enabled: !_busy,
            textInputAction: TextInputAction.next,
            decoration: fieldDecoration(
              'Administrator username',
              Icons.person_outline_rounded,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            enabled: !_busy,
            obscureText: true,
            onSubmitted: (_) {
              if (!_busy) _login();
            },
            decoration: fieldDecoration('Password', Icons.lock_outline_rounded),
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _busy ? null : _login,
              style: ElevatedButton.styleFrom(
                backgroundColor: coral,
                foregroundColor: Colors.white,
                disabledBackgroundColor: coral.withValues(alpha: 0.5),
                elevation: 1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              child: _busy
                  ? const SizedBox(
                      height: 19,
                      width: 19,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'SIGN IN',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.3,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Authorized administrators only',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Color(0xFF90909A)),
          ),
        ],
      ),
    );

    Widget brandPanel() => Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [coral, pink],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Image.asset(
              'assets/images/pig.png',
              width: 210,
              height: 210,
              fit: BoxFit.contain,
            ),

            const SizedBox(height: 20),
            const SizedBox(height: 22),
            const Text(
              'Welcome Back!',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 15),
            const Text(
              'Manage your livestock business securely, all in one place.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 14, height: 1.6),
            ),
            const SizedBox(height: 28),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white70),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Text(
                'MEAT LIVESTOCK MANAGEMENT',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 850 : 460),
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 28,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: wide
                  ? SizedBox(
                      height: 500,
                      child: Row(
                        children: [
                          Expanded(child: loginForm()),
                          Expanded(child: brandPanel()),
                        ],
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          height: 105,
                          width: double.infinity,
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(colors: [coral, pink]),
                            ),
                            child: const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.agriculture_rounded,
                                  color: Colors.white,
                                  size: 38,
                                ),
                                SizedBox(height: 8),
                                Text(
                                  'MEAT LIVESTOCK MANAGEMENT',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.7,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        loginForm(),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _sales.where((s) {
      final matches =
          '${s['customer_name']} ${s['transaction_uuid']} ${s['product_name']}'
              .toLowerCase()
              .contains(_search.text.trim().toLowerCase());
      return matches &&
          (_statusFilter == 'All' ||
              (_statusFilter == 'Voided' ? _voided(s) : !_voided(s)));
    }).toList();
    final active = _sales.where((s) => !_voided(s)).toList();
    final total = active.fold<double>(0, (sum, s) => sum + _number(s['total']));
    final paid = active.fold<double>(
      0,
      (sum, s) => sum + _number(s['amount_paid']),
    );
    final balance = active.fold<double>(
      0,
      (sum, s) => sum + _number(s['balance']),
    );
    final screenWidth = MediaQuery.sizeOf(context).width;
    final pad = screenWidth < 600 ? 12.0 : 24.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final cols = available >= 1050
            ? 5
            : available >= 670
            ? 3
            : available >= 390
            ? 2
            : 1;
        const spacing = 12.0;
        final cardWidth = ((available - pad * 2 - spacing * (cols - 1)) / cols)
            .clamp(1.0, 10000.0);
        return ListView(
          padding: EdgeInsets.all(pad),
          children: [
            if (_token == null) ...[
              Text(
                'Administrator',
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text('Ask your IT Administrator in this section.'),
              if (_message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              _styledLogin(),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [_coral, _pink]),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Icon(
                      Icons.admin_panel_settings_rounded,
                      size: 38,
                      color: Colors.white,
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Administrator Dashboard',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Signed in: $_adminName',
                          style: const TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              await _refresh();
                              await _refreshUsers();
                            }),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white70),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _logout,
                      icon: const Icon(Icons.logout),
                      label: const Text('Sign out'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white70),
                      ),
                    ),
                  ],
                ),
              ),
              if (_message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  SizedBox(
                    width: cardWidth,
                    child: _metric(
                      'Active transactions',
                      '${active.length}',
                      Icons.receipt_long_outlined,
                    ),
                  ),
                  SizedBox(
                    width: cardWidth,
                    child: _metric(
                      'Voided transactions',
                      '${_sales.length - active.length}',
                      Icons.block_outlined,
                    ),
                  ),
                  SizedBox(
                    width: cardWidth,
                    child: _metric(
                      'Total sales',
                      _cash(total),
                      Icons.point_of_sale,
                    ),
                  ),
                  SizedBox(
                    width: cardWidth,
                    child: _metric(
                      'Collected',
                      _cash(paid),
                      Icons.payments_outlined,
                    ),
                  ),
                  SizedBox(
                    width: cardWidth,
                    child: _metric(
                      'Outstanding',
                      _cash(balance),
                      Icons.account_balance_wallet_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _usersPanel(),
              const SizedBox(height: 16),
              _adminSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Transaction Management',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        labelText: 'Find transaction or customer',
                        filled: true,
                        fillColor: const Color(0xFFF6F5F7),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final filter in const ['All', 'Active', 'Voided'])
                          ChoiceChip(
                            label: Text(filter),
                            selected: _statusFilter == filter,
                            selectedColor: _coral.withValues(alpha: 0.15),
                            onSelected: (_) =>
                                setState(() => _statusFilter = filter),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text('${visible.length} of ${_sales.length} transactions'),
                    const SizedBox(height: 8),
                    for (final sale in visible)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF9F8FA),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${sale['customer_name']} — ${sale['product_name']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: _ink,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 14,
                              runSpacing: 5,
                              children: [
                                Text('Total: ${_cash(sale['total'])}'),
                                Text('Paid: ${_cash(sale['amount_paid'])}'),
                                Text('Balance: ${_cash(sale['balance'])}'),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '${sale['transaction_uuid']} ${_voided(sale) ? '• VOIDED' : ''}',
                              softWrap: true,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF777781),
                              ),
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                TextButton(
                                  onPressed: _busy || _voided(sale)
                                      ? null
                                      : () => _edit(sale, voidSale: false),
                                  child: const Text('Edit'),
                                ),
                                TextButton(
                                  onPressed: _busy || _voided(sale)
                                      ? null
                                      : () => _edit(sale, voidSale: true),
                                  child: const Text('Void'),
                                ),
                                TextButton(
                                  onPressed: _busy ? null : () => _audit(sale),
                                  child: const Text('Audit'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    if (visible.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No transactions found.'),
                      ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
