import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import 'app_date_field.dart';
import 'drawer_behavior.dart';
import 'job_search_field.dart';
import 'models.dart';
import 'pocketbase_service.dart';
import 'purchase_order_pdf.dart';
import 'supplier_search_field.dart';
import 'workspace_layout.dart';
import 'workspace_scaffold.dart';

class PurchaseOrderDetailScreen extends StatefulWidget {
  final PurchaseOrder? purchaseOrder;
  final VoidCallback? onClosed;
  final bool embedded;

  /// Prefill when opening a New PO from Duplicate (lines without ids).
  final Map<String, dynamic>? duplicateSeed;

  /// Embedded list panel: hand seed back so the parent can open New.
  final ValueChanged<Map<String, dynamic>>? onDuplicate;

  const PurchaseOrderDetailScreen({
    super.key,
    this.purchaseOrder,
    this.onClosed,
    this.embedded = false,
    this.duplicateSeed,
    this.onDuplicate,
  });

  @override
  State<PurchaseOrderDetailScreen> createState() =>
      _PurchaseOrderDetailScreenState();
}

class _PurchaseOrderDetailScreenState extends State<PurchaseOrderDetailScreen>
    with AutoOpenDrawerMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  @override
  GlobalKey<ScaffoldState> get scaffoldKey => _scaffoldKey;

  final _poNumberCtrl = TextEditingController();
  final _dateCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _shipToCtrl = TextEditingController();
  final _orderRefCtrl = TextEditingController();
  final _depositCtrl = TextEditingController();

  List<dynamic> _suppliers = [];
  List<dynamic> _jobs = [];
  List<Map<String, dynamic>> _lines = [];
  String? _supplierId;
  String? _jobId;
  String _status = 'draft';
  String _currency = 'CAD';
  bool _gstChecked = false;
  bool _pstChecked = false;
  bool _depositChecked = false;
  /// When true, deposit is committed: show formatted text, hide the input.
  bool _depositCommitted = false;
  double? _depositValue;
  bool _loading = true;
  bool _saving = false;
  String? _id;

  static const double _gstRate = 0.05;
  static const double _pstRate = 0.07;
  static final _moneyFmt = NumberFormat('#,##0.00');

  static const _statuses = [
    ('draft', 'Draft'),
    ('sent', 'Sent'),
    ('closed', 'Closed'),
  ];

  bool get _isNew => _id == null;

  String get _title =>
      _isNew ? 'New Purchase Order' : 'Edit Purchase Order';

  static const double _fieldHeight = 48;

  InputDecoration _dec(String label) => InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
        // Keep the title on the outline even when the field is empty
        // (otherwise multiline/empty fields center the label inside).
        floatingLabelBehavior: FloatingLabelBehavior.always,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      );

  Widget _fixedHeightField(Widget child) => SizedBox(
        height: _fieldHeight,
        child: child,
      );

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poNumberCtrl.dispose();
    _dateCtrl.dispose();
    _notesCtrl.dispose();
    _shipToCtrl.dispose();
    _orderRefCtrl.dispose();
    _depositCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final pb = PocketBaseService();
      final suppliers = await pb.getSuppliers();
      List<dynamic> jobs = [];
      try {
        jobs = await pb.getJobs();
      } catch (_) {}

      if (widget.purchaseOrder != null) {
        final po = widget.purchaseOrder!;
        _id = po.id;
        _poNumberCtrl.text = po.poNumber;
        _dateCtrl.text = formatAppDate(po.poDate);
        _notesCtrl.text = po.notes ?? '';
        _shipToCtrl.text = po.shipTo ?? '';
        _supplierId = po.supplierId;
        _jobId = po.jobId;
        _status = po.status;
        _currency = po.currency == 'USD' ? 'USD' : 'CAD';
        _orderRefCtrl.text = po.orderReference ?? '';
        _gstChecked = po.includeGst;
        _pstChecked = po.includePst;
        if (po.deposit != null && po.deposit! > 0) {
          _depositChecked = true;
          _depositCommitted = true;
          _depositValue = po.deposit;
          _depositCtrl.text = _moneyFmt.format(po.deposit!);
        }
        final lineRecords = await pb.getPurchaseOrderLines(po.id);
        _lines = [
          for (final r in lineRecords)
            {
              'id': r.id,
              ...Map<String, dynamic>.from(
                r.data as Map<String, dynamic>? ?? {},
              ),
            },
        ];
      } else {
        final seed = widget.duplicateSeed;
        if (seed != null) {
          _applyDuplicateSeed(seed);
        } else {
          _dateCtrl.text = formatAppDate(DateTime.now());
          _lines = [
            {'description': '', 'quantity': 1, 'sort_order': 0},
          ];
        }
        final n = await pb.allocatePurchaseOrderNumber();
        _poNumberCtrl.text = n;
      }

      if (!mounted) return;
      _suppliers = suppliers;
      _jobs = jobs;
      if (_shipToCtrl.text.trim().isEmpty) {
        final addr = _supplierAddress(_supplierId);
        if (addr.isNotEmpty) _shipToCtrl.text = addr;
      }
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error loading PO: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  String _money(double amount) =>
      '\$${_moneyFmt.format(amount)} $_currency';

  String _moneyAmount(double amount) => '\$${_moneyFmt.format(amount)}';

  double _round2(double v) => (v * 100).roundToDouble() / 100;

  double? _linesSubtotal() {
    var sum = 0.0;
    var any = false;
    for (final line in _lines) {
      final desc = '${line['description'] ?? ''}'.trim();
      if (desc.isEmpty) continue;
      final unit = (line['unit_price'] as num?)?.toDouble();
      if (unit == null) continue;
      final qty = (line['quantity'] as num?) ?? 1;
      sum += qty * unit;
      any = true;
    }
    return any ? _round2(sum) : null;
  }

  double? _gstAmount() {
    final sub = _linesSubtotal();
    if (!_gstChecked || sub == null) return null;
    return _round2(sub * _gstRate);
  }

  double? _pstAmount() {
    final sub = _linesSubtotal();
    if (!_pstChecked || sub == null) return null;
    return _round2(sub * _pstRate);
  }

  double? _grandTotal() {
    final sub = _linesSubtotal();
    if (sub == null) return null;
    return _round2(sub + (_gstAmount() ?? 0) + (_pstAmount() ?? 0));
  }

  double? _parseMoneyInput(String raw) {
    final cleaned = raw.trim().replaceAll(',', '').replaceAll(r'$', '');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  double? _depositAmount() {
    if (!_depositChecked) return null;
    if (_depositCommitted && _depositValue != null) {
      return _round2(_depositValue!);
    }
    final v = _parseMoneyInput(_depositCtrl.text);
    if (v == null || v <= 0) return null;
    return _round2(v);
  }

  void _commitDepositFromField() {
    final v = _parseMoneyInput(_depositCtrl.text);
    setState(() {
      if (v == null || v <= 0) {
        _depositCommitted = false;
        _depositValue = null;
        _depositCtrl.clear();
        return;
      }
      _depositValue = _round2(v);
      _depositCommitted = true;
      _depositCtrl.text = _moneyFmt.format(_depositValue!);
    });
  }

  void _onDepositCheckbox(bool? checked) {
    setState(() {
      final on = checked == true;
      if (!on) {
        _depositChecked = false;
        _depositCommitted = false;
        _depositValue = null;
        _depositCtrl.clear();
        return;
      }
      // Turning on always starts a fresh entry (toggle off/on to re-edit).
      _depositChecked = true;
      _depositCommitted = false;
      _depositValue = null;
      _depositCtrl.clear();
    });
  }

  double? _balanceAmount() {
    final grand = _grandTotal();
    final dep = _depositAmount();
    if (grand == null || dep == null) return null;
    return _round2(grand - dep);
  }

  String _supplierAddress(String? supplierId) {
    if (supplierId == null || supplierId.isEmpty) return '';
    try {
      final s = _suppliers.firstWhere((x) => x.id == supplierId);
      final d = s.data as Map<String, dynamic>? ?? {};
      return '${d['address'] ?? ''}'.trim();
    } catch (_) {
      return '';
    }
  }

  void _onSupplierSelected(String? id) {
    final addr = _supplierAddress(id);
    setState(() {
      _supplierId = id;
      if (addr.isNotEmpty) {
        _shipToCtrl.text = addr;
      }
    });
  }

  List<String> _supplierPdfLines() {
    if (_supplierId == null || _supplierId!.isEmpty) return const [];
    try {
      final s = _suppliers.firstWhere((x) => x.id == _supplierId);
      final d = s.data as Map<String, dynamic>? ?? {};
      final lines = <String>[];
      final name = '${d['company_name'] ?? d['name'] ?? ''}'.trim();
      if (name.isNotEmpty) lines.add(name);
      final addr = '${d['address'] ?? ''}'.trim();
      if (addr.isNotEmpty) {
        lines.addAll(
          addr.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty),
        );
      }
      final phone = '${d['phone'] ?? ''}'.trim();
      if (phone.isNotEmpty) lines.add(phone);
      final email = '${d['email'] ?? ''}'.trim();
      if (email.isNotEmpty) lines.add(email);
      return lines;
    } catch (_) {
      return const [];
    }
  }

  String _jobPdfLabel() {
    if (_jobId == null || _jobId!.isEmpty) return '';
    try {
      final j = _jobs.firstWhere((x) => x.id == _jobId);
      return JobSearchField.labelFor(j);
    } catch (_) {
      return '';
    }
  }

  void _applyDuplicateSeed(Map<String, dynamic> seed) {
    _supplierId = seed['supplierId'] as String?;
    _jobId = seed['jobId'] as String?;
    _status = '${seed['status'] ?? 'draft'}';
    if (_status != 'draft' && _status != 'sent' && _status != 'closed') {
      _status = 'draft';
    }
    _currency = '${seed['currency'] ?? 'CAD'}';
    _notesCtrl.text = '${seed['notes'] ?? ''}';
    _shipToCtrl.text = '${seed['shipTo'] ?? ''}';
    _orderRefCtrl.text = '${seed['orderReference'] ?? ''}';
    _gstChecked = seed['includeGst'] == true;
    _pstChecked = seed['includePst'] == true;
    final deposit = seed['deposit'];
    if (deposit is num) {
      _depositChecked = true;
      _depositCommitted = true;
      _depositValue = deposit.toDouble();
      _depositCtrl.text = _moneyFmt.format(_depositValue);
    } else {
      _depositChecked = false;
      _depositCommitted = false;
      _depositValue = null;
      _depositCtrl.clear();
    }
    _dateCtrl.text = formatAppDate(DateTime.now());
    final rawLines = seed['lines'];
    if (rawLines is List && rawLines.isNotEmpty) {
      _lines = [
        for (final line in rawLines)
          if (line is Map)
            Map<String, dynamic>.from(line)
              ..remove('id')
              ..remove('purchase_order'),
      ];
    }
    if (_lines.isEmpty) {
      _lines = [
        {'description': '', 'quantity': 1, 'sort_order': 0},
      ];
    }
  }

  Map<String, dynamic> _buildDuplicateSeed() => {
        'supplierId': _supplierId,
        'jobId': _jobId,
        'status': 'draft',
        'currency': _currency,
        'notes': _notesCtrl.text.trim(),
        'shipTo': _shipToCtrl.text.trim(),
        'orderReference': _orderRefCtrl.text.trim(),
        'includeGst': _gstChecked,
        'includePst': _pstChecked,
        'deposit': _depositAmount(),
        'lines': [
          for (final line in _lines)
            Map<String, dynamic>.from(line)
              ..remove('id')
              ..remove('purchase_order'),
        ],
      };

  Future<void> _duplicate() async {
    final seed = _buildDuplicateSeed();
    if (widget.embedded) {
      widget.onDuplicate?.call(seed);
      return;
    }
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PurchaseOrderDetailScreen(duplicateSeed: seed),
      ),
    );
    if (saved == true && mounted) {
      if (widget.onClosed != null) {
        widget.onClosed!();
      } else {
        Navigator.pop(context, true);
      }
    }
  }

  Future<bool> _save({bool popOnSuccess = false}) async {
    final poNumber = _poNumberCtrl.text.trim();
    if (poNumber.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PO number is required')),
      );
      return false;
    }
    final date = parseAppDate(_dateCtrl.text);
    if (date == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid PO date')),
      );
      return false;
    }

    setState(() => _saving = true);
    try {
      final pb = PocketBaseService();
      final total = _grandTotal();
      final deposit = _depositAmount();
      String id;
      if (_isNew) {
        final created = await pb.createPurchaseOrder(
          poNumber: poNumber,
          poDate: date,
          status: _status,
          supplierId: _supplierId,
          jobId: _jobId,
          notes: _notesCtrl.text.trim(),
          shipTo: _shipToCtrl.text.trim(),
          orderReference: _orderRefCtrl.text.trim(),
          includeGst: _gstChecked,
          includePst: _pstChecked,
          deposit: deposit,
          currency: _currency,
          total: total,
        );
        id = created.id as String;
        _id = id;
      } else {
        id = _id!;
        await pb.updatePurchaseOrder(
          id,
          poNumber: poNumber,
          poDate: date,
          status: _status,
          supplierId: _supplierId ?? '',
          jobId: _jobId ?? '',
          notes: _notesCtrl.text.trim(),
          shipTo: _shipToCtrl.text.trim(),
          orderReference: _orderRefCtrl.text.trim(),
          includeGst: _gstChecked,
          includePst: _pstChecked,
          deposit: deposit,
          clearDeposit: deposit == null,
          currency: _currency,
          total: total,
          clearTotal: total == null,
        );
      }
      await pb.replacePurchaseOrderLines(purchaseOrderId: id, lines: _lines);
      if (!mounted) return true;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isNew ? 'Purchase order created' : 'Purchase order saved'),
          backgroundColor: Colors.green,
        ),
      );
      if (popOnSuccess) {
        if (widget.embedded) {
          widget.onClosed?.call();
        } else {
          Navigator.pop(context, true);
        }
      }
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save failed: $e'), backgroundColor: Colors.red),
      );
      return false;
    }
  }

  Future<void> _exportPdf({required bool print}) async {
    final ok = await _save();
    if (!ok || !mounted) return;
    final date = parseAppDate(_dateCtrl.text) ?? DateTime.now();
    final pdfLines = <PurchaseOrderPdfLine>[
      for (final line in _lines)
        if ('${line['description'] ?? ''}'.trim().isNotEmpty)
          PurchaseOrderPdfLine(
            quantity: (line['quantity'] as num?) ?? 1,
            description: '${line['description']}'.trim(),
            unitPrice: (line['unit_price'] as num?)?.toDouble(),
          ),
    ];
    if (pdfLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one line before PDF')),
      );
      return;
    }
    try {
      final statusLabel = _statuses
          .where((s) => s.$1 == _status)
          .map((s) => s.$2)
          .firstWhere((_) => true, orElse: () => _status);
      final bytes = await buildPurchaseOrderPdf(
        PurchaseOrderPdfData(
          poNumber: _poNumberCtrl.text.trim(),
          poDate: date,
          statusLabel: statusLabel,
          currency: _currency,
          supplierLines: _supplierPdfLines(),
          jobLabel: _jobPdfLabel(),
          orderReference: _orderRefCtrl.text.trim(),
          shipTo: _shipToCtrl.text.trim(),
          notes: _notesCtrl.text.trim(),
          lines: pdfLines,
          subtotal: _linesSubtotal(),
          gstAmount: _gstAmount(),
          pstAmount: _pstAmount(),
          grandTotal: _grandTotal(),
          deposit: _depositAmount(),
          balance: _balanceAmount(),
        ),
      );
      final name = _poNumberCtrl.text.trim().replaceAll(RegExp(r'[^\w\-]+'), '_');
      if (print) {
        await Printing.layoutPdf(name: name, onLayout: (_) async => bytes);
      } else {
        await Printing.sharePdf(bytes: bytes, filename: '$name.pdf');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('PDF failed: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _delete() async {
    if (_id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete purchase order?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await PocketBaseService().deletePurchaseOrder(_id!);
      if (!mounted) return;
      if (widget.embedded) {
        widget.onClosed?.call();
      } else {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Widget _buildEmbeddedHeader(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: scheme.outlineVariant),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  _title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Close',
              onPressed: widget.onClosed,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final subtotal = _linesSubtotal();
    final grand = _grandTotal();
    final deposit = _depositAmount();
    final balance = _balanceAmount();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // 3 equal columns — PO # / Date / Status
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: _fixedHeightField(
                TextField(
                  controller: _poNumberCtrl,
                  decoration: _dec('PO number'),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _fixedHeightField(
                AppDateField(
                  controller: _dateCtrl,
                  isDense: true,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                  decoration: _dec('Date'),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _fixedHeightField(
                DropdownButtonFormField<String>(
                  // ignore: deprecated_member_use
                  value: _statuses.any((s) => s.$1 == _status)
                      ? _status
                      : 'draft',
                  decoration: _dec('Status'),
                  items: [
                    for (final s in _statuses)
                      DropdownMenuItem(value: s.$1, child: Text(s.$2)),
                  ],
                  onChanged: (v) => setState(() => _status = v ?? 'draft'),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Same 3 columns — Supplier / Order ref / Linked job
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: _fixedHeightField(
                SupplierSearchField(
                  suppliers: _suppliers,
                  selectedSupplierId: _supplierId,
                  noneOptionLabel: 'Select supplier',
                  decoration: _dec('Supplier'),
                  onSupplierSelected: _onSupplierSelected,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _fixedHeightField(
                TextField(
                  controller: _orderRefCtrl,
                  decoration: _dec('Order reference'),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _fixedHeightField(
                JobSearchField(
                  jobs: _jobs,
                  selectedJobId: _jobId,
                  noneOptionLabel: '— None —',
                  decoration: _dec('Linked job'),
                  onJobSelected: (id) => setState(() => _jobId = id),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _shipToCtrl,
                maxLines: 3,
                decoration: _dec('Ship to'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _notesCtrl,
                maxLines: 3,
                decoration: _dec('Notes'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              'Lines',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () {
                setState(() {
                  _lines.add({
                    'description': '',
                    'quantity': 1,
                    'sort_order': _lines.length,
                  });
                });
              },
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add line'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...List.generate(_lines.length, (i) {
          final line = _lines[i];
          final unit = (line['unit_price'] as num?)?.toDouble();
          final qty = (line['quantity'] as num?) ?? 1;
          final lineTotal = unit == null ? null : qty * unit;
          final descText = '${line['description'] ?? ''}';
          final descLines =
              descText.isEmpty ? 1 : '\n'.allMatches(descText).length + 1;
          final rowHeight =
              (_fieldHeight + (descLines - 1) * 22.0).clamp(_fieldHeight, 160.0);
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SizedBox(
              height: rowHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 72,
                    child: TextFormField(
                      key: ValueKey('po_qty_${line['id'] ?? 'n'}_$i'),
                      initialValue: '${line['quantity'] ?? 1}',
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      textAlignVertical: TextAlignVertical.center,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      decoration: _dec('Qty').copyWith(
                        alignLabelWithHint: true,
                      ),
                      onChanged: (v) {
                        setState(() {
                          _lines[i]['quantity'] =
                              num.tryParse(v.trim()) ?? 1;
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PoLineDescriptionField(
                      key: ValueKey('po_desc_${line['id'] ?? 'n'}_$i'),
                      initialValue: descText,
                      decoration: _dec('Description'),
                      onChanged: (v) {
                        _lines[i]['description'] = v;
                        setState(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 160,
                    child: TextFormField(
                      key: ValueKey('po_unit_${line['id'] ?? 'n'}_$i'),
                      initialValue:
                          unit == null ? '' : unit.toStringAsFixed(2),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      textAlignVertical: TextAlignVertical.center,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      decoration: _dec('Unit').copyWith(
                        alignLabelWithHint: true,
                      ),
                      onChanged: (v) {
                        setState(() {
                          final t = v.trim();
                          if (t.isEmpty) {
                            _lines[i].remove('unit_price');
                          } else {
                            _lines[i]['unit_price'] = double.tryParse(t);
                          }
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 168,
                    child: TextFormField(
                      key: ValueKey(
                        'po_sub_${line['id'] ?? 'n'}_${lineTotal}_$i',
                      ),
                      initialValue: lineTotal == null
                          ? '—'
                          : _moneyAmount(_round2(lineTotal.toDouble())),
                      readOnly: true,
                      textAlignVertical: TextAlignVertical.center,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      decoration: _dec('Subtotal').copyWith(
                        alignLabelWithHint: true,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove line',
                    onPressed: () => setState(() => _lines.removeAt(i)),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
          );
        }),
        const SizedBox(height: 16),
        // Match Purchases: GST / PST / USD (+ rare Deposit) on the right.
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Spacer(),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: _gstChecked,
                      onChanged: (v) =>
                          setState(() => _gstChecked = v == true),
                    ),
                    const Text('GST'),
                    const SizedBox(width: 12),
                    Checkbox(
                      value: _pstChecked,
                      onChanged: (v) =>
                          setState(() => _pstChecked = v == true),
                    ),
                    const Text('PST'),
                    const SizedBox(width: 12),
                    Checkbox(
                      value: _currency == 'USD',
                      onChanged: (v) => setState(
                        () => _currency = v == true ? 'USD' : 'CAD',
                      ),
                    ),
                    const Text('USD'),
                    const SizedBox(width: 12),
                    Checkbox(
                      value: _depositChecked,
                      onChanged: _onDepositCheckbox,
                    ),
                    const Text('Deposit'),
                  ],
                ),
                const SizedBox(height: 8),
                if (subtotal != null) Text('Subtotal: ${_money(subtotal)}'),
                if (_gstAmount() != null)
                  Text('GST: ${_money(_gstAmount()!)}'),
                if (_pstAmount() != null)
                  Text('PST: ${_money(_pstAmount()!)}'),
                const SizedBox(height: 4),
                Text(
                  grand == null ? 'Total: —' : 'Total: ${_money(grand)}',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                if (_depositChecked && !_depositCommitted) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: 160,
                    height: 40,
                    child: TextField(
                      controller: _depositCtrl,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      textAlign: TextAlign.right,
                      decoration: const InputDecoration(
                        isDense: true,
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        hintText: 'Deposit amount',
                      ),
                      onEditingComplete: _commitDepositFromField,
                      onTapOutside: (_) => _commitDepositFromField(),
                    ),
                  ),
                ],
                if (_depositChecked && _depositCommitted && deposit != null) ...[
                  const SizedBox(height: 4),
                  Text('Deposit: ${_money(deposit)}'),
                  Text(
                    'Balance: ${_money(balance ?? 0)}',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ],
            ),
            const SizedBox(width: 8),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _saving ? null : () => _save(popOnSuccess: false),
              icon: _saving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save),
              label: Text(_saving ? 'Saving…' : 'Save'),
            ),
            if (!_isNew)
              OutlinedButton.icon(
                onPressed: _saving ? null : _duplicate,
                icon: const Icon(Icons.copy_all),
                label: const Text('Duplicate'),
              ),
            OutlinedButton.icon(
              onPressed: _saving ? null : () => _exportPdf(print: true),
              icon: const Icon(Icons.print),
              label: const Text('Print PDF'),
            ),
            OutlinedButton.icon(
              onPressed: _saving ? null : () => _exportPdf(print: false),
              icon: const Icon(Icons.picture_as_pdf),
              label: const Text('Export PDF'),
            ),
            if (!_isNew)
              TextButton(
                onPressed: _saving ? null : _delete,
                style: TextButton.styleFrom(foregroundColor: Colors.red),
                child: const Text('Delete'),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      final scheme = Theme.of(context).colorScheme;
      return Material(
        color: scheme.surface,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: scheme.outlineVariant),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildEmbeddedHeader(context),
              Expanded(child: _body()),
            ],
          ),
        ),
      );
    }

    return WorkspaceScaffold(
      scaffoldKey: _scaffoldKey,
      appBar: AppBar(
        title: Text(_title),
        leading: workspaceMenuLeading(context),
      ),
      body: _body(),
    );
  }
}

/// Line description: fills row height; Shift+Enter inserts a new line.
class _PoLineDescriptionField extends StatefulWidget {
  final String initialValue;
  final InputDecoration decoration;
  final ValueChanged<String> onChanged;

  const _PoLineDescriptionField({
    super.key,
    required this.initialValue,
    required this.decoration,
    required this.onChanged,
  });

  @override
  State<_PoLineDescriptionField> createState() =>
      _PoLineDescriptionFieldState();
}

class _PoLineDescriptionFieldState extends State<_PoLineDescriptionField> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _focusNode = FocusNode(onKeyEvent: _onKeyEvent);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final shift = HardwareKeyboard.instance.logicalKeysPressed.contains(
          LogicalKeyboardKey.shiftLeft,
        ) ||
        HardwareKeyboard.instance.logicalKeysPressed.contains(
          LogicalKeyboardKey.shiftRight,
        );
    if (!shift) return KeyEventResult.ignored;

    final text = _controller.text;
    final sel = _controller.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final next = text.replaceRange(start, end, '\n');
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + 1),
    );
    widget.onChanged(next);
    setState(() {});
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focusNode,
      expands: true,
      maxLines: null,
      minLines: null,
      textAlignVertical: TextAlignVertical.center,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      decoration: widget.decoration.copyWith(alignLabelWithHint: true),
      onChanged: widget.onChanged,
    );
  }
}
