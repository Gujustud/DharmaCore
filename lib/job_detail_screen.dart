import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_date_field.dart';
import 'workspace_layout.dart';
import 'workspace_scaffold.dart';
import 'auth_service.dart';
import 'drawer_behavior.dart';
import 'label_print_service.dart';
import 'material_lot_picker.dart';
import 'material_stock_dialogs.dart' show JobMaterialCutsSection;
import 'packing_slip_screen.dart';
import 'part_images_panel.dart';
import 'pocketbase_service.dart';
import 'quote_detail_screen.dart';
import 'quote_sidebar.dart';
import 'supplier_search_field.dart';
import 'tracking_link.dart';
import 'ui_breakpoints.dart';

/// Job workspace aligned with DharmaCore `JobDetail.jsx` (see `c:\dharmacore\frontend\src\pages\JobDetail.jsx`):
/// Notion-style detail rows + images/notes column for existing jobs. New jobs keep a full editor form.
class JobDetailScreen extends StatefulWidget {
  final dynamic job;

  const JobDetailScreen({super.key, this.job});

  @override
  State<JobDetailScreen> createState() => _JobDetailScreenState();
}

class _JobDetailScreenState extends State<JobDetailScreen> with AutoOpenDrawerMixin {
  static const _statusOptions = [
    ('planning', 'Planning'),
    ('in_progress', 'In progress'),
    ('done', 'Done'),
    ('cancelled', 'Cancel'),
  ];

  static const _trackingStatusOptions = [
    ('not_shipped', 'Not yet'),
    ('in_transit', 'In transit'),
    ('delivered', 'Delivered'),
  ];

  final _jobNumberController = TextEditingController();
  final _customerNameController = TextEditingController();
  final _partsDescriptionController = TextEditingController();
  final _dueDateController = TextEditingController();
  final _completionDateController = TextEditingController();
  final _shipDateController = TextEditingController();
  final _deliveredDateController = TextEditingController();
  final _trackingNumber1Controller = TextEditingController();
  final _trackingLink1Controller = TextEditingController();
  final _trackingNumber2Controller = TextEditingController();
  final _trackingLink2Controller = TextEditingController();
  final _waveInvoiceNumberController = TextEditingController();
  final _poNumberController = TextEditingController();
  final _materialLotController = TextEditingController();
  final _materialSourceController = TextEditingController();
  final _projectNotesController = TextEditingController();
  final _shipToOverrideController = TextEditingController();

  List<dynamic> _customers = [];
  List<dynamic> _quotes = [];
  List<dynamic> _suppliers = [];
  List<dynamic> _shipTos = [];
  List<Map<String, dynamic>> _jobLines = [];
  String? _customerId;
  String? _quoteId;
  String? _shipToId;
  String? _materialSourceVendorId;
  /// Linked purchase line for mill cert PDFs (`jobs.material_purchase_item`).
  String? _materialPurchaseItemId;
  MaterialLotPick? _materialLotPick;
  String _status = 'planning';
  String _trackingStatus = 'not_shipped';
  bool _loading = true;
  bool _isSaving = false;
  bool _showTracking2 = false;
  bool _showShipOverride = false;
  List<String> _partImages = [];

  /// Lot as loaded, so saving an untouched lot never clears one that was
  /// filled in on the server meanwhile (e.g. by cutting material for the job).
  String? _loadedMaterialPurchaseItemId;
  String _loadedMaterialLot = '';

  /// Fresh record from server (expand, created, updated); null while new job.
  dynamic _record;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  GlobalKey<ScaffoldState> get scaffoldKey => _scaffoldKey;

  bool get _isNew => widget.job == null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String? _relationId(dynamic v) {
    if (v == null || v.toString().isEmpty) return null;
    if (v is String) return v;
    if (v is Map && v['id'] != null) return v['id'].toString();
    return v.toString();
  }

  void _setDate(TextEditingController c, dynamic v) {
    if (v == null || v.toString().isEmpty) {
      c.text = '';
      return;
    }
    c.text = formatAppDateText(v.toString());
  }

  void _populateFromRecord(Map<String, dynamic> d) {
    _jobNumberController.text = '${d['job_number'] ?? ''}';
    _customerNameController.text = '${d['customer_name'] ?? ''}';
    _partsDescriptionController.text = '${d['parts_description'] ?? ''}';
    _customerId = _relationId(d['customer']);
    _quoteId = _relationId(d['quote']);
    _materialSourceVendorId = _relationId(d['material_source_vendor']);

    final st = '${d['status'] ?? 'planning'}';
    _status = _statusOptions.any((o) => o.$1 == st) ? st : 'planning';

    final ts = '${d['tracking_status'] ?? 'not_shipped'}';
    _trackingStatus = _trackingStatusOptions.any((o) => o.$1 == ts) ? ts : 'not_shipped';

    _setDate(_dueDateController, d['due_date']);
    _setDate(_completionDateController, d['completion_date']);
    _setDate(_shipDateController, d['ship_date']);
    _setDate(_deliveredDateController, d['delivered_date']);

    _trackingNumber1Controller.text = '${d['tracking_number_1'] ?? ''}';
    _trackingLink1Controller.text = '${d['tracking_link_1'] ?? ''}';
    _trackingNumber2Controller.text = '${d['tracking_number_2'] ?? ''}';
    _trackingLink2Controller.text = '${d['tracking_link_2'] ?? ''}';
    _waveInvoiceNumberController.text = '${d['wave_invoice_number'] ?? ''}';
    _poNumberController.text = '${d['po_number'] ?? ''}';
    _materialLotController.text = '${d['material_lot'] ?? ''}';
    _materialSourceController.text = '${d['material_source'] ?? ''}';
    _projectNotesController.text = '${d['project_notes'] ?? ''}';
    _shipToId = _relationId(d['ship_to']);
    _shipToOverrideController.text = '${d['ship_to_override'] ?? ''}';
    _partImages = PartImagesPanel.normalizeFilenames(d['part_images']);
    _showTracking2 = _trackingNumber2Controller.text.trim().isNotEmpty;
    _showShipOverride = _shipToOverrideController.text.trim().isNotEmpty;
    _hydrateMaterialLotFromRecord(d);
    _loadedMaterialPurchaseItemId = _materialPurchaseItemId;
    _loadedMaterialLot = _materialLotController.text.trim();
  }

  void _hydrateMaterialLotFromRecord(Map<String, dynamic> d) {
    _materialPurchaseItemId = _relationId(d['material_purchase_item']);
    _materialLotPick = null;
    try {
      final expand = _record?.expand?['material_purchase_item'];
      final raw = (expand is List && expand.isNotEmpty) ? expand.first : expand;
      if (raw != null) {
        final pick = MaterialLotPick.fromRecord(raw);
        if (pick.heatLot.isNotEmpty) {
          _materialLotPick = pick;
          _materialPurchaseItemId = pick.purchaseItemId;
          if (_materialLotController.text.trim().isEmpty) {
            _materialLotController.text = pick.heatLot;
          }
        }
      }
    } catch (_) {}
    // Expand missing (older list payload) — fetch linked line for cert chips.
    if (_materialLotPick == null &&
        _materialPurchaseItemId != null &&
        _materialPurchaseItemId!.isNotEmpty) {
      _loadLinkedMaterialLot(_materialPurchaseItemId!);
    }
  }

  Future<void> _loadLinkedMaterialLot(String purchaseItemId) async {
    try {
      final record = await PocketBaseService().getPurchaseItem(purchaseItemId);
      if (!mounted) return;
      final pick = MaterialLotPick.fromRecord(record);
      if (pick.heatLot.isEmpty) return;
      setState(() {
        _materialLotPick = pick;
        _materialPurchaseItemId = pick.purchaseItemId;
        if (_materialLotController.text.trim().isEmpty) {
          _materialLotController.text = pick.heatLot;
        }
      });
    } catch (_) {}
  }

  Future<void> _pickMaterialLot() async {
    final picked = await showMaterialLotPicker(
      context,
      selectedPurchaseItemId: _materialPurchaseItemId,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _materialLotPick = picked;
      _materialPurchaseItemId = picked.purchaseItemId;
      _materialLotController.text = picked.heatLot;
      if (picked.supplierId != null &&
          picked.supplierId!.isNotEmpty &&
          (_materialSourceVendorId == null ||
              _materialSourceVendorId!.isEmpty)) {
        _materialSourceVendorId = picked.supplierId;
      }
    });
  }

  void _clearMaterialLot() {
    setState(() {
      _materialLotPick = null;
      _materialPurchaseItemId = null;
      _materialLotController.clear();
    });
  }

  Future<void> _openMillCert(dynamic record, String filename) async {
    final url = PocketBaseService().pb.files.getUrl(record, filename);
    final uri = Uri.parse(url.toString());
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open $filename')),
      );
    }
  }

  Widget _materialLotPickerField(BuildContext context, {bool compact = false}) {
    final scheme = Theme.of(context).colorScheme;
    final lotText = _materialLotController.text.trim();
    final hasLink = _materialPurchaseItemId != null;
    final label = lotText.isNotEmpty
        ? lotText
        : (hasLink ? 'Linked lot' : '');
    final subtitle = _materialLotPick == null
        ? null
        : [
            _materialLotPick!.materialLabel,
            if (_materialLotPick!.supplierName.isNotEmpty)
              _materialLotPick!.supplierName,
          ].join(' · ');
    final certs = _materialLotPick?.millCertNames ?? const <String>[];
    final certRecord = _materialLotPick?.record;

    final field = InputDecorator(
      decoration: (compact
              ? QuoteSidebarTheme.fieldDecoration(context).copyWith(
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                )
              : QuoteSidebarTheme.fieldDecoration(context))
          .copyWith(
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (lotText.isNotEmpty || hasLink)
              IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.clear, size: 18),
                onPressed: _clearMaterialLot,
              ),
            IconButton(
              tooltip: 'Search lots',
              icon: const Icon(Icons.search, size: 20),
              onPressed: _pickMaterialLot,
            ),
          ],
        ),
      ),
      child: InkWell(
        onTap: _pickMaterialLot,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (label.isNotEmpty)
                Text(
                  label,
                  style: TextStyle(
                    fontSize: compact ? 14 : 15,
                    color: lotText.isEmpty && !hasLink
                        ? scheme.onSurfaceVariant
                        : null,
                    fontWeight:
                        lotText.isNotEmpty ? FontWeight.w600 : FontWeight.w400,
                  ),
                )
              else
                SizedBox(height: compact ? 20 : 22),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field,
        if (certs.isNotEmpty && certRecord != null) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final name in certs)
                ActionChip(
                  avatar: const Icon(Icons.picture_as_pdf, size: 16),
                  label: Text(name, overflow: TextOverflow.ellipsis),
                  onPressed: () => _openMillCert(certRecord, name),
                ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  void dispose() {
    for (final c in [
      _jobNumberController,
      _customerNameController,
      _partsDescriptionController,
      _dueDateController,
      _completionDateController,
      _shipDateController,
      _deliveredDateController,
      _trackingNumber1Controller,
      _trackingLink1Controller,
      _trackingNumber2Controller,
      _trackingLink2Controller,
      _waveInvoiceNumberController,
      _poNumberController,
      _materialLotController,
      _materialSourceController,
      _projectNotesController,
      _shipToOverrideController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final pb = PocketBaseService();
      if (!_isNew && widget.job != null) {
        try {
          _record = await pb.getJob(widget.job.id as String);
          _populateFromRecord(_record.data as Map<String, dynamic>? ?? {});
        } catch (_) {
          _record = widget.job;
          _populateFromRecord(widget.job.data as Map<String, dynamic>? ?? {});
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Could not refresh job; showing cached data.')),
            );
          }
        }
      } else {
        _record = null;
      }

      // Load related lists independently so one missing collection (e.g. local
      // demo without suppliers) does not skip job lines / ship-tos.
      List<dynamic> customers = [];
      List<dynamic> quotes = [];
      List<dynamic> suppliers = [];
      try {
        customers = await pb.getCustomers();
      } catch (_) {}
      try {
        quotes = await pb.getQuotes();
      } catch (_) {}
      try {
        suppliers = await pb.getSuppliers();
      } catch (_) {}
      List<dynamic> shipTos = [];
      List<Map<String, dynamic>> jobLines = [];
      final customerId = _customerId;
      if (customerId != null && customerId.isNotEmpty) {
        try {
          shipTos = await pb.getCustomerShipTos(customerId);
        } catch (_) {}
      }
      String? linesLoadError;
      if (!_isNew && widget.job != null) {
        try {
          final rawLines = await pb.getJobLineItems(widget.job.id as String);
          jobLines = [
            for (final row in rawLines)
              {
                'id': row.id,
                ...Map<String, dynamic>.from(row.data as Map<String, dynamic>? ?? {}),
              },
          ];
        } catch (e) {
          linesLoadError = e.toString();
        }

        // No saved job lines yet: seed from the linked quote so you only
        // delete anything that was not ordered (instead of retyping).
        if (jobLines.isEmpty &&
            _quoteId != null &&
            _quoteId!.isNotEmpty &&
            linesLoadError == null) {
          try {
            final quoteLines = await pb.getQuoteLineItems(_quoteId!);
            jobLines = [
              for (var i = 0; i < quoteLines.length; i++)
                () {
                  final d = quoteLines[i].data as Map<String, dynamic>? ?? {};
                  final part = '${d['part_number'] ?? ''}'.trim();
                  return <String, dynamic>{
                    'description': part.isEmpty ? 'Unnamed Part' : part,
                    'quantity': d['part_quantity'] ?? 1,
                    'sort_order': i,
                    'quote_line_item': quoteLines[i].id,
                  };
                }(),
            ];
          } catch (_) {}
        }

        // Last resort: parse the text snapshot into editable rows.
        if (jobLines.isEmpty && linesLoadError == null) {
          jobLines = _jobLinesFromPartsDescription(
            _partsDescriptionController.text,
          );
        }
      }
      if (mounted) {
        setState(() {
          _customers = customers;
          _quotes = quotes;
          _suppliers = suppliers;
          _shipTos = shipTos;
          _jobLines = jobLines;
          _loading = false;
        });
        if (linesLoadError != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error loading job parts: $linesLoadError'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  /// Parse `parts_description` bullets into editable job-line maps.
  List<Map<String, dynamic>> _jobLinesFromPartsDescription(String raw) {
    final out = <Map<String, dynamic>>[];
    var i = 0;
    for (final line in raw.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      final cleaned = t.replaceFirst(RegExp(r'^•\s*'), '');
      final m = RegExp(r'^(.*)\s*\(qty\s*([^)]+)\)\s*$', caseSensitive: false)
          .firstMatch(cleaned);
      final desc = (m?.group(1) ?? cleaned).trim();
      final qty = num.tryParse('${m?.group(2) ?? 1}'.trim()) ?? 1;
      if (desc.isEmpty) continue;
      out.add({
        'description': desc,
        'quantity': qty,
        'sort_order': i++,
      });
    }
    return out;
  }

  String _quoteLabel(dynamic quote) {
    final d = quote.data as Map<String, dynamic>? ?? {};
    final jn = '${d['job_number'] ?? ''}'.trim();
    if (jn.isNotEmpty) return jn;
    return quote.id.toString();
  }

  String _customerLabel(dynamic c) {
    final d = c.data as Map<String, dynamic>? ?? {};
    return '${d['company'] ?? d['name'] ?? c.id}'.trim();
  }

  Map<String, dynamic>? _expandData(dynamic expanded) {
    if (expanded == null) return null;
    if (expanded is List && expanded.isNotEmpty) {
      return expanded.first.data as Map<String, dynamic>?;
    }
    if (expanded.data != null) {
      return expanded.data as Map<String, dynamic>?;
    }
    return null;
  }

  dynamic _expandedQuote() {
    final record = _record;
    if (record == null) return null;
    final expand = record.expand;
    if (expand == null || expand['quote'] == null) return null;
    final q = expand['quote'];
    if (q is List && q.isNotEmpty) return q.first;
    return q;
  }

  String? _linkedQuoteDisplayLabel() {
    final q = _expandedQuote();
    if (q != null) return _quoteLabel(q);
    if (_quoteId == null) return null;
    try {
      final match = _quotes.where((x) => x.id == _quoteId);
      if (match.isEmpty) return 'Quote $_quoteId';
      return _quoteLabel(match.first);
    } catch (_) {
      return 'Quote';
    }
  }

  String? _formatStamp(dynamic raw) {
    if (raw == null || '$raw'.isEmpty) return null;
    try {
      return DateFormat.yMMMd().add_jm().format(DateTime.parse(raw.toString()));
    } catch (_) {
      return raw.toString();
    }
  }

  void _onQuoteChanged(String? quoteId) {
    setState(() {
      _quoteId = quoteId;
      if (quoteId == null) return;
      final match = _quotes.where((q) => q.id == quoteId);
      if (match.isEmpty) return;
      final qData = match.first.data as Map<String, dynamic>? ?? {};
      final custFromQuote = _relationId(qData['customer']);
      if (custFromQuote != null) {
        _customerId = custFromQuote;
      }
      final cn = '${qData['customer_name'] ?? ''}'.trim();
      if (cn.isNotEmpty) {
        _customerNameController.text = cn;
      }
    });
  }

  String? _optText(TextEditingController c) {
    final t = c.text.trim();
    return t.isEmpty ? null : t;
  }

  /// Normalize controller text to month/day/year display. Returns false if invalid.
  bool _normalizeDateField(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) {
      if (c.text.isNotEmpty) c.text = '';
      return true;
    }
    final d = parseAppDate(t);
    if (d == null) return false;
    final normalized = formatAppDate(d);
    if (c.text != normalized) c.text = normalized;
    return true;
  }

  String? _optDate(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    final d = parseAppDate(t);
    if (d == null) return t; // leave as-is; save validates first
    return formatAppDateIso(d);
  }

  Map<String, dynamic> _buildBody() {
    return {
      'job_number': _jobNumberController.text.trim(),
      'status': _status,
      'tracking_status': _trackingStatus,
      'customer': _customerId,
      'quote': _quoteId,
      'material_source_vendor': _materialSourceVendorId,
      'customer_name': _optText(_customerNameController),
      'parts_description': _optText(_partsDescriptionController),
      'due_date': _optDate(_dueDateController),
      'completion_date': _optDate(_completionDateController),
      'ship_date': _optDate(_shipDateController),
      'delivered_date': _optDate(_deliveredDateController),
      'tracking_number_1': _optText(_trackingNumber1Controller),
      'tracking_link_1': _optText(_trackingLink1Controller),
      'tracking_number_2': _optText(_trackingNumber2Controller),
      'tracking_link_2': _optText(_trackingLink2Controller),
      'wave_invoice_number': _optText(_waveInvoiceNumberController),
      'po_number': _optText(_poNumberController),
      if (_isNew || _materialLotController.text.trim() != _loadedMaterialLot)
        'material_lot': _optText(_materialLotController),
      if (_isNew ||
          (_materialPurchaseItemId ?? '') !=
              (_loadedMaterialPurchaseItemId ?? ''))
        'material_purchase_item': _materialPurchaseItemId,
      'material_source': _optText(_materialSourceController),
      'project_notes': _optText(_projectNotesController),
      'ship_to': _shipToId,
      'ship_to_override': _optText(_shipToOverrideController),
    };
  }

  Future<void> _save() async {
    if (_jobNumberController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Job number is required')),
      );
      return;
    }

    final dateFields = [
      ('Due date', _dueDateController),
      ('Completion date', _completionDateController),
      ('Ship date', _shipDateController),
      ('Delivered date', _deliveredDateController),
    ];
    for (final (label, c) in dateFields) {
      if (!_normalizeDateField(c)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$label must be a valid date (Nov 14, 2026 or 11/14/2026)',
            ),
          ),
        );
        return;
      }
    }

    setState(() => _isSaving = true);
    try {
      final pb = PocketBaseService();
      final body = _buildBody();
      // Prefer structured lines for the searchable snapshot when present.
      if (_jobLines.isNotEmpty) {
        body['parts_description'] =
            PocketBaseService.partsDescriptionFromJobLines(_jobLines);
      }
      String jobId;
      if (_isNew) {
        final created = await pb.createJob(body);
        jobId = created.id as String;
      } else {
        jobId = widget.job.id as String;
        await pb.updateJob(jobId, body);
      }
      if (_jobLines.isNotEmpty || !_isNew) {
        await pb.replaceJobLineItems(jobId: jobId, lines: _jobLines);
      }
      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isNew ? 'Job added' : 'Job updated'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      setState(() => _isSaving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _openPackingSlip() async {
    if (_isNew || widget.job == null) return;
    // Persist ship-to / lines first so the slip matches the form.
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      final pb = PocketBaseService();
      final jobId = widget.job.id as String;
      final body = _buildBody();
      if (_jobLines.isNotEmpty) {
        body['parts_description'] =
            PocketBaseService.partsDescriptionFromJobLines(_jobLines);
      }
      await pb.updateJob(jobId, body);
      // Only rewrite lines when the form has them; an empty list would wipe
      // server rows if related-data load failed (e.g. missing suppliers).
      if (_jobLines.isNotEmpty) {
        await pb.replaceJobLineItems(jobId: jobId, lines: _jobLines);
      }
      if (!mounted) return;
      setState(() => _isSaving = false);
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => PackingSlipScreen(jobId: jobId),
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open packing slip: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _reloadShipTosForCustomer(String? customerId) async {
    if (customerId == null || customerId.isEmpty) {
      setState(() {
        _shipTos = [];
        _shipToId = null;
      });
      return;
    }
    try {
      final sites = await PocketBaseService().getCustomerShipTos(customerId);
      if (!mounted) return;
      setState(() {
        _shipTos = sites;
        if (_shipToId != null &&
            !sites.any((s) => s.id == _shipToId)) {
          _shipToId = null;
        }
      });
    } catch (_) {}
  }

  Future<void> _openLinkedQuote() async {
    final id = _quoteId;
    if (id == null || id.isEmpty) return;
    try {
      final q = await PocketBaseService().getQuote(id);
      if (!mounted) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (context) => QuoteDetailScreen(quote: q)),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open quote: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _confirmDelete() async {
    if (_isNew || widget.job == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete job'),
        content: const Text(
          'Delete this job? Its parts/line items will be removed too. This cannot be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _isSaving = true);
    try {
      await PocketBaseService().deleteJob(widget.job.id as String);
      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Job deleted'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Delete failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Color _labelColor(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFD1D5DB)
        : const Color(0xFF374151);
  }

  Widget _labeledField(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
    int maxLines = 1,
    TextInputType? keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: _labelColor(context),
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: keyboardType,
          style: const TextStyle(fontSize: 15),
          decoration: QuoteSidebarTheme.fieldDecoration(context),
        ),
      ],
    );
  }

  InputDecoration _dropdownDecoration(BuildContext context) {
    return QuoteSidebarTheme.fieldDecoration(context).copyWith(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    );
  }

  TextStyle _notionLabelStyle(BuildContext context) {
    return TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF9CA3AF)
          : const Color(0xFF6B7280),
    );
  }

  ({Color bg, Color border, Color fg}) _statusPillPalette(String v, bool dark) {
    switch (v) {
      case 'planning':
        return dark
            ? (bg: const Color(0xFF2563EB), border: const Color(0xFF3B82F6), fg: Colors.white)
            : (bg: const Color(0xFFEFF6FF), border: const Color(0xFFBFDBFE), fg: const Color(0xFF1E40AF));
      case 'in_progress':
        return dark
            ? (bg: const Color(0xFFD97706), border: const Color(0xFFF59E0B), fg: Colors.white)
            : (bg: const Color(0xFFFFFBEB), border: const Color(0xFFFDE68A), fg: const Color(0xFF92400E));
      case 'done':
        return dark
            ? (bg: const Color(0xFF16A34A), border: const Color(0xFF22C55E), fg: Colors.white)
            : (bg: const Color(0xFFF0FDF4), border: const Color(0xFFBBF7D0), fg: const Color(0xFF166534));
      case 'cancelled':
      default:
        return dark
            ? (bg: const Color(0xFF4B5563), border: const Color(0xFF6B7280), fg: Colors.white)
            : (bg: const Color(0xFFF3F4F6), border: const Color(0xFFE5E7EB), fg: const Color(0xFF374151));
    }
  }

  ({Color bg, Color border, Color fg}) _trackingPillPalette(String v, bool dark) {
    switch (v) {
      case 'in_transit':
        return dark
            ? (bg: const Color(0xFFD97706), border: const Color(0xFFF59E0B), fg: Colors.white)
            : (bg: const Color(0xFFFFFBEB), border: const Color(0xFFFDE68A), fg: const Color(0xFF92400E));
      case 'delivered':
        return dark
            ? (bg: const Color(0xFF16A34A), border: const Color(0xFF22C55E), fg: Colors.white)
            : (bg: const Color(0xFFF0FDF4), border: const Color(0xFFBBF7D0), fg: const Color(0xFF166534));
      case 'not_shipped':
      default:
        return dark
            ? (bg: const Color(0xFF4B5563), border: const Color(0xFF6B7280), fg: Colors.white)
            : (bg: const Color(0xFFF3F4F6), border: const Color(0xFFE5E7EB), fg: const Color(0xFF374151));
    }
  }

  Widget _jobStatusPill(BuildContext context, String value, String label) {
    final selected = _status == value;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = _statusPillPalette(value, dark);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => setState(() => _status = value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: c.bg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected ? QuoteSidebarTheme.primary(context) : c.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.fg),
          ),
        ),
      ),
    );
  }

  Widget _jobTrackingPill(
    BuildContext context,
    String value,
    String label, {
    bool expand = false,
  }) {
    final selected = _trackingStatus == value;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = _trackingPillPalette(value, dark);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => setState(() => _trackingStatus = value),
        child: Container(
          width: expand ? double.infinity : null,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          alignment: expand ? Alignment.center : null,
          decoration: BoxDecoration(
            color: c.bg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected ? QuoteSidebarTheme.primary(context) : c.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: expand ? TextAlign.center : TextAlign.start,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.fg),
          ),
        ),
      ),
    );
  }

  String _displayTrackingUrl(String number, TextEditingController manualLink) {
    final auto = generateTrackingLink(number);
    if (auto.isNotEmpty) return auto;
    return manualLink.text.trim();
  }

  Future<void> _openExternalUrl(String url) async {
    final u = Uri.tryParse(url);
    if (u == null || !u.hasScheme) return;
    if (await canLaunchUrl(u)) {
      await launchUrl(u, mode: LaunchMode.externalApplication);
    }
  }

  /// "Track on DHL" (etc.) — no raw URL. Null when we can't build a link.
  Widget? _trackCarrierButton(
    BuildContext context, {
    required String trackingNumber,
    required String url,
  }) {
    if (url.isEmpty) return null;
    final carrier = trackingCarrierName(trackingNumber) ?? 'carrier';
    return TextButton(
      onPressed: () => _openExternalUrl(url),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Track on $carrier'),
          const SizedBox(width: 4),
          Icon(
            Icons.open_in_new,
            size: 14,
            color: QuoteSidebarTheme.primary(context),
          ),
        ],
      ),
    );
  }

  /// A delivered date means delivered; a ship date moves "not shipped" to
  /// "in transit". Never moves the status backwards.
  void _syncTrackingFromDates() {
    if (parseAppDate(_deliveredDateController.text) != null) {
      _trackingStatus = 'delivered';
    } else if (_trackingStatus == 'not_shipped' &&
        parseAppDate(_shipDateController.text) != null) {
      _trackingStatus = 'in_transit';
    }
  }

  /// Editable date + calendar. Type `11/14/2026` or `Nov 14, 2026`, or pick.
  Widget _jobDateField(BuildContext context, TextEditingController c) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: AppDateField(
        controller: c,
        enabled: !_isSaving,
        isDense: true,
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
        decoration: QuoteSidebarTheme.fieldDecoration(context).copyWith(
          hintText: 'Nov 14, 2026 or 11/14/2026',
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        ),
        onDateChanged: (_) => setState(_syncTrackingFromDates),
      ),
    );
  }

  /// Compact secondary action (DharmaCore header `Button variant="secondary"`).
  Widget _headerActionButton(
    BuildContext context, {
    required String label,
    VoidCallback? onPressed,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: BorderSide(
          color: isDark ? const Color(0xFF9CA3AF) : const Color(0xFF9CA3AF),
        ),
        backgroundColor: isDark ? const Color(0xFF6B7280) : const Color(0xFFE5E7EB),
        foregroundColor: isDark ? Colors.white : const Color(0xFF1F2937),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Text(
        label,
        style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
      ),
    );
  }

  String _customerSubtitle() {
    if (_record != null && _record.expand != null) {
      final map = _expandData(_record.expand['customer']);
      if (map != null) {
        final co = '${map['company'] ?? ''}'.trim();
        if (co.isNotEmpty) return co;
        final na = '${map['name'] ?? ''}'.trim();
        if (na.isNotEmpty) return na;
      }
    }
    final snap = _customerNameController.text.trim();
    if (snap.isNotEmpty) return snap;
    return '—';
  }

  String? _expandedMaterialVendorName() {
    if (_record == null || _record.expand == null) return null;
    final v = _record.expand['material_source_vendor'];
    final m = _expandData(v);
    if (m == null) return null;
    return '${m['company_name'] ?? m['name'] ?? ''}'.trim();
  }

  Widget _sectionHeading(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: _labelColor(context),
        ),
      ),
    );
  }

  /// Date with a short label above the field (for 2-up rows).
  Widget _stackedDateField(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: _notionLabelStyle(context)),
        const SizedBox(height: 4),
        _jobDateField(context, controller),
      ],
    );
  }

  Widget _compactTextField(
    BuildContext context,
    TextEditingController controller, {
    String? hint,
    int maxLines = 1,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      style: const TextStyle(fontSize: 14),
      decoration: QuoteSidebarTheme.fieldDecoration(context).copyWith(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        hintText: hint,
      ),
      onChanged: onChanged,
    );
  }

  Widget _existingJobHeaderBar(BuildContext context) {
    final jn = _jobNumberController.text.trim();
    final narrow = MediaQuery.sizeOf(context).width < 640;
    final scheme = Theme.of(context).colorScheme;

    final secondary = <Widget>[
      if (!_isNew)
        _headerActionButton(
          context,
          label: 'Packing slip',
          onPressed: _isSaving ? null : _openPackingSlip,
        ),
      if (AuthService.instance.canSeeQuotes &&
          _quoteId != null &&
          _quoteId!.isNotEmpty)
        _headerActionButton(
          context,
          label: 'View quote',
          onPressed: _isSaving ? null : _openLinkedQuote,
        ),
    ];

    final saveBtn = FilledButton(
      onPressed: _isSaving ? null : _save,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Text(_isSaving ? 'Saving…' : 'Save'),
    );

    final overflow = PopupMenuButton<String>(
      tooltip: 'More',
      enabled: !_isSaving,
      onSelected: (v) {
        if (v == 'delete') _confirmDelete();
      },
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: 'delete',
          child: Text('Delete job', style: TextStyle(color: Colors.red)),
        ),
      ],
      icon: const Icon(Icons.more_vert),
    );

    final titleBlock = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconButton(
          tooltip: 'Back to jobs',
          onPressed: _isSaving ? null : () => Navigator.maybePop(context),
          icon: const Icon(Icons.arrow_back),
          visualDensity: VisualDensity.compact,
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                jn.isEmpty ? 'Job' : jn,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 2),
              Text(
                _customerSubtitle(),
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.72),
                    ),
              ),
            ],
          ),
        ),
      ],
    );

    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          titleBlock,
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [...secondary, saveBtn, overflow],
          ),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: titleBlock),
        const SizedBox(width: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [...secondary, saveBtn, overflow],
        ),
      ],
    );
  }

  Widget _dharmaLeftDetailsCard(BuildContext context) {
    final link1 =
        _displayTrackingUrl(_trackingNumber1Controller.text, _trackingLink1Controller);
    final link2 =
        _displayTrackingUrl(_trackingNumber2Controller.text, _trackingLink2Controller);

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sectionHeading(context, 'Status and dates'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _statusOptions
                  .map((o) => _jobStatusPill(context, o.$1, o.$2))
                  .toList(),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _stackedDateField(
                    context,
                    label: 'Due date',
                    controller: _dueDateController,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _stackedDateField(
                    context,
                    label: 'Completed',
                    controller: _completionDateController,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _stackedDateField(
                    context,
                    label: 'Shipped',
                    controller: _shipDateController,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _stackedDateField(
                    context,
                    label: 'Delivered',
                    controller: _deliveredDateController,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text('Shipping', style: _notionLabelStyle(context)),
            const SizedBox(height: 6),
            Row(
              children: [
                for (var i = 0; i < _trackingStatusOptions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _jobTrackingPill(
                      context,
                      _trackingStatusOptions[i].$1,
                      _trackingStatusOptions[i].$2,
                      expand: true,
                    ),
                  ),
                ],
              ],
            ),
            const Divider(height: 28),
            _sectionHeading(context, 'Billing'),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('PO number', style: _notionLabelStyle(context)),
                      const SizedBox(height: 4),
                      _compactTextField(context, _poNumberController),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Wave invoice', style: _notionLabelStyle(context)),
                      const SizedBox(height: 4),
                      _compactTextField(context, _waveInvoiceNumberController),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 28),
            _sectionHeading(context, 'Shipping'),
            Text('Ship to', style: _notionLabelStyle(context)),
            const SizedBox(height: 4),
            DropdownButtonFormField<String?>(
              // ignore: deprecated_member_use
              value: _shipTos.any((s) => s.id == _shipToId) ? _shipToId : null,
              decoration: QuoteSidebarTheme.fieldDecoration(context).copyWith(
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Customer address'),
                ),
                for (final site in _shipTos)
                  DropdownMenuItem<String?>(
                    value: site.id as String,
                    child: Text(
                      () {
                        final d = site.data as Map<String, dynamic>? ?? {};
                        final label = '${d['label'] ?? ''}'.trim();
                        final def = d['is_default'] == true ? ' (default)' : '';
                        return label.isEmpty ? site.id.toString() : '$label$def';
                      }(),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _shipToId = v),
            ),
            if (!_showShipOverride)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _showShipOverride = true),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('+ One-off address'),
                ),
              )
            else ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text('Ship override', style: _notionLabelStyle(context)),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _showShipOverride = false;
                      _shipToOverrideController.clear();
                    }),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Hide'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              _compactTextField(
                context,
                _shipToOverrideController,
                maxLines: 3,
                hint: 'One-off address',
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text('Tracking number', style: _notionLabelStyle(context)),
                ),
                TextButton(
                  onPressed: () => setState(() => _showTracking2 = !_showTracking2),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(_showTracking2 ? 'Hide 2nd' : '+ Add 2nd'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: _compactTextField(
                    context,
                    _trackingNumber1Controller,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                if (_trackCarrierButton(
                      context,
                      trackingNumber: _trackingNumber1Controller.text,
                      url: link1,
                    )
                    case final track1?) ...[
                  const SizedBox(width: 8),
                  track1,
                ],
              ],
            ),
            if (_showTracking2) ...[
              const SizedBox(height: 8),
              Text('Tracking number 2', style: _notionLabelStyle(context)),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: _compactTextField(
                      context,
                      _trackingNumber2Controller,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  if (_trackCarrierButton(
                        context,
                        trackingNumber: _trackingNumber2Controller.text,
                        url: link2,
                      )
                      case final track2?) ...[
                    const SizedBox(width: 8),
                    track2,
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _dharmaMaterialCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sectionHeading(context, 'Material'),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Source', style: _notionLabelStyle(context)),
                      const SizedBox(height: 4),
                      SupplierSearchField(
                        suppliers: _suppliers,
                        selectedSupplierId: _materialSourceVendorId,
                        selectedLabelFallback: _expandedMaterialVendorName(),
                        noneOptionLabel: 'Select vendor',
                        decoration: _dropdownDecoration(context),
                        onSupplierSelected: (id) =>
                            setState(() => _materialSourceVendorId = id),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Lot', style: _notionLabelStyle(context)),
                      const SizedBox(height: 4),
                      _materialLotPickerField(context, compact: true),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.job != null)
              JobMaterialCutsSection(jobId: widget.job.id as String),
          ],
        ),
      ),
    );
  }

  Widget _dharmaRightColumn(BuildContext context) {
    final images = PartImagesPanel(
      recordId: widget.job?.id as String?,
      collectionName: 'jobs',
      filenames: _partImages,
      fillHeight: false,
      compactEmpty: true,
      horizontalScroll: true,
      saveFirstHint: 'Save this job first to upload images or PDFs.',
      onFilenamesChanged: (list) => setState(() => _partImages = list),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sectionHeading(context, 'Images'),
                images,
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: _jobPartsEditor(context, compact: true),
          ),
        ),
        const SizedBox(height: 16),
        _dharmaMaterialCard(context),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sectionHeading(context, 'Notes'),
                TextField(
                  controller: _projectNotesController,
                  maxLines: 3,
                  style: const TextStyle(fontSize: 14),
                  decoration: QuoteSidebarTheme.fieldDecoration(context).copyWith(
                    hintText: 'Project notes…',
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExistingJobBody(BuildContext context, {required bool wide}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _existingJobHeaderBar(context),
        const SizedBox(height: 20),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _dharmaLeftDetailsCard(context)),
              const SizedBox(width: 16),
              Expanded(child: _dharmaRightColumn(context)),
            ],
          )
        else ...[
          _dharmaLeftDetailsCard(context),
          const SizedBox(height: 16),
          _dharmaRightColumn(context),
        ],
      ],
    );
  }

  Widget _buildNewJobBody(BuildContext context, {required bool wide}) {
    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _headerCard(context),
        const SizedBox(height: 16),
        _jobLinesCard(context),
        const SizedBox(height: 16),
        _datesCard(context),
        const SizedBox(height: 16),
        _shippingCard(context),
        const SizedBox(height: 16),
        _materialsCard(context),
        const SizedBox(height: 16),
        _notesImagesCard(context),
      ],
    );
    final sidebar = _sidebar(context);
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 3, child: mainColumn),
          const SizedBox(width: 16),
          SizedBox(width: 360, child: sidebar),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        mainColumn,
        const SizedBox(height: 24),
        sidebar,
      ],
    );
  }

  Widget _headerCard(BuildContext context) {
    final customers = [..._customers]..sort((a, b) {
        final an = _customerLabel(a).toLowerCase();
        final bn = _customerLabel(b).toLowerCase();
        return an.compareTo(bn);
      });

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _labeledField(
                    context,
                    label: 'Job number *',
                    controller: _jobNumberController,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Quote',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: _labelColor(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      DropdownButtonFormField<String?>(
                        key: ValueKey('job_quote_${_quoteId ?? 'none'}'),
                        initialValue:
                            _quoteId != null && _quotes.any((q) => q.id == _quoteId) ? _quoteId : null,
                        decoration: _dropdownDecoration(context),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('— None —')),
                          ..._quotes.map(
                            (q) => DropdownMenuItem<String?>(
                              value: q.id as String,
                              child: Text(_quoteLabel(q)),
                            ),
                          ),
                        ],
                        onChanged: _onQuoteChanged,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Customer',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: _labelColor(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      DropdownButtonFormField<String?>(
                        key: ValueKey('job_customer_${_customerId ?? 'none'}'),
                        initialValue: _customerId != null &&
                                customers.any((c) => c.id == _customerId)
                            ? _customerId
                            : null,
                        decoration: _dropdownDecoration(context),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('— None —')),
                          ...customers.map(
                            (c) => DropdownMenuItem<String?>(
                              value: c.id as String,
                              child: Text(_customerLabel(c)),
                            ),
                          ),
                        ],
                        onChanged: (id) {
                          setState(() {
                            _customerId = id;
                            if (id != null) {
                              try {
                                final c = customers.firstWhere((x) => x.id == id);
                                _customerNameController.text = _customerLabel(c);
                              } catch (_) {}
                            }
                          });
                          _reloadShipTosForCustomer(id);
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _labeledField(
                    context,
                    label: 'Customer name (snapshot)',
                    controller: _customerNameController,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _statusOptions.map((o) {
                      final selected = _status == o.$1;
                      return ChoiceChip(
                        label: Text(o.$2),
                        selected: selected,
                        onSelected: (_) => setState(() => _status = o.$1),
                      );
                    }).toList(),
                  ),
                ),
                if (!_isNew && _record != null)
                  Text(
                    'Updated: ${_formatStamp(_record.updated) ?? '—'}',
                    style: TextStyle(fontSize: 12, color: Colors.grey[700]),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _labeledField(
              context,
              label: 'Parts description',
              controller: _partsDescriptionController,
              maxLines: 3,
            ),
          ],
        ),
      ),
    );
  }

  Widget _labeledDateField(BuildContext context, String label, TextEditingController c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: _labelColor(context),
          ),
        ),
        const SizedBox(height: 4),
        _jobDateField(context, c),
      ],
    );
  }

  Widget _datesCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Dates', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _labeledDateField(context, 'Due date', _dueDateController),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _labeledDateField(context, 'Completion date', _completionDateController),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _labeledDateField(context, 'Ship date', _shipDateController),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _labeledDateField(context, 'Delivered date', _deliveredDateController),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _shippingCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Shipping & tracking', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _trackingStatusOptions.map((o) {
                final selected = _trackingStatus == o.$1;
                return ChoiceChip(
                  label: Text(o.$2),
                  selected: selected,
                  onSelected: (_) => setState(() => _trackingStatus = o.$1),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            Text(
              'Ship to',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: _labelColor(context),
              ),
            ),
            const SizedBox(height: 4),
            DropdownButtonFormField<String?>(
              // ignore: deprecated_member_use
              value: _shipTos.any((s) => s.id == _shipToId) ? _shipToId : null,
              decoration: _dropdownDecoration(context),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('— Use customer address / override —'),
                ),
                for (final site in _shipTos)
                  DropdownMenuItem<String?>(
                    value: site.id as String,
                    child: Text(
                      () {
                        final d = site.data as Map<String, dynamic>? ?? {};
                        final label = '${d['label'] ?? ''}'.trim();
                        final def = d['is_default'] == true ? ' (default)' : '';
                        return label.isEmpty ? site.id.toString() : '$label$def';
                      }(),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _shipToId = v),
            ),
            const SizedBox(height: 12),
            _labeledField(
              context,
              label: 'Ship-to override (one-off; leaves saved sites unchanged)',
              controller: _shipToOverrideController,
              maxLines: 3,
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _labeledField(
                    context,
                    label: 'Tracking number 1',
                    controller: _trackingNumber1Controller,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _labeledField(
                    context,
                    label: 'Tracking link 1',
                    controller: _trackingLink1Controller,
                    keyboardType: TextInputType.url,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _labeledField(
                    context,
                    label: 'Tracking number 2',
                    controller: _trackingNumber2Controller,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _labeledField(
                    context,
                    label: 'Tracking link 2',
                    controller: _trackingLink2Controller,
                    keyboardType: TextInputType.url,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Editable job parts list (seeded from quote / snapshot). [compact] for
  /// the existing-job notes column.
  Widget _jobPartsEditor(BuildContext context, {bool compact = false}) {
    final titleStyle = compact
        ? TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: _labelColor(context),
          )
        : Theme.of(context).textTheme.titleMedium;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compact) const SizedBox(height: 6),
        Row(
          children: [
            Expanded(child: Text(compact ? 'Parts' : 'Parts in this job', style: titleStyle)),
            TextButton.icon(
              onPressed: () {
                setState(() {
                  _jobLines.add({
                    'description': '',
                    'quantity': 1,
                    'sort_order': _jobLines.length,
                  });
                });
              },
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_jobLines.isEmpty)
          Text(
            'No parts yet. Add one, or link a quote.',
            style: TextStyle(fontSize: 14, color: Colors.grey[600]),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                const SizedBox(width: 24), // line number gutter
                SizedBox(
                  width: compact ? 56 : 72,
                  child: Text(
                    'Qty',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _labelColor(context),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Description',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _labelColor(context),
                    ),
                  ),
                ),
                const SizedBox(width: 96), // print + delete gutters
              ],
            ),
          ),
          ...List.generate(_jobLines.length, (i) {
            final line = _jobLines[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 24,
                    child: Text('${i + 1}.'),
                  ),
                  SizedBox(
                    width: compact ? 56 : 72,
                    child: TextFormField(
                      key: ValueKey('job_line_qty_${line['id'] ?? 'new'}_$i'),
                      initialValue: '${line['quantity'] ?? 1}',
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onChanged: (v) {
                        final n = num.tryParse(v.trim()) ?? 1;
                        _jobLines[i]['quantity'] = n;
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      key: ValueKey('job_line_desc_${line['id'] ?? 'new'}_$i'),
                      initialValue: '${line['description'] ?? ''}',
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onChanged: (v) => _jobLines[i]['description'] = v,
                    ),
                  ),
                  SizedBox(
                    width: 96,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Print bag label',
                          onPressed: () => _openPartBagLabelDialog(i),
                          icon: const Icon(Icons.print_outlined),
                        ),
                        IconButton(
                          tooltip: 'Remove (not ordered)',
                          onPressed: () => setState(() => _jobLines.removeAt(i)),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }



  Future<void> _openPartBagLabelDialog(int index) async {
    if (index < 0 || index >= _jobLines.length) return;
    final line = _jobLines[index];
    final partCtrl = TextEditingController(
      text: '${line['description'] ?? ''}'.trim(),
    );
    final qtyCtrl = TextEditingController(
      text: '${line['quantity'] ?? 1}'.trim(),
    );
    final materialCtrl = TextEditingController(
      text: _materialLotController.text.trim().isNotEmpty
          ? _materialLotController.text.trim()
          : _materialSourceController.text.trim(),
    );
    final poCtrl = TextEditingController(text: _poNumberController.text.trim());

    var usePart = true;
    var useQty = true;
    var useMaterial = false;
    var usePo = false;
    var printing = false;

    Future<void> handlePrint(StateSetter setDialogState) async {
      if (printing) return;
      if (!usePart && !useQty && !useMaterial && !usePo) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Select at least one field to print.')),
        );
        return;
      }
      setDialogState(() => printing = true);
      try {
        await LabelPrintService.printBagLabel(
          partNumber: partCtrl.text,
          quantity: qtyCtrl.text,
          material: materialCtrl.text,
          po: poCtrl.text,
          includePartNumber: usePart,
          includeQuantity: useQty,
          includeMaterial: useMaterial,
          includePo: usePo,
        );
        if (!mounted) return;
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              kIsWeb
                  ? 'Opened system print for bag label (${LabelPrintService.targetBagLabelLengthMm.round()}mm).'
                  : 'Bag label sent to Brother printer.',
            ),
            backgroundColor: Colors.green,
          ),
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Print failed: $e'), backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) setDialogState(() => printing = false);
      }
    }

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Print bag label'),
            content: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _bagRow(
                    label: 'Part number',
                    checked: usePart,
                    onChecked: (v) => setDialogState(() => usePart = v),
                    controller: partCtrl,
                  ),
                  _bagRow(
                    label: 'QTY',
                    checked: useQty,
                    onChecked: (v) => setDialogState(() => useQty = v),
                    controller: qtyCtrl,
                  ),
                  _bagRow(
                    label: 'Material',
                    checked: useMaterial,
                    onChecked: (v) => setDialogState(() => useMaterial = v),
                    controller: materialCtrl,
                  ),
                  _bagRow(
                    label: 'PO',
                    checked: usePo,
                    onChecked: (v) => setDialogState(() => usePo = v),
                    controller: poCtrl,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: printing ? null : () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                onPressed: printing ? null : () => handlePrint(setDialogState),
                icon: printing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.print, size: 16),
                label: const Text('Print'),
              ),
            ],
          ),
        );
      },
    );

    partCtrl.dispose();
    qtyCtrl.dispose();
    materialCtrl.dispose();
    poCtrl.dispose();
  }

  Widget _bagRow({
    required String label,
    required bool checked,
    required ValueChanged<bool> onChecked,
    required TextEditingController controller,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(
            width: 130,
            child: CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: checked,
              title: Text(label),
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) => onChecked(v ?? false),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              enabled: checked,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _jobLinesCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: _jobPartsEditor(context),
      ),
    );
  }

  Widget _materialsCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Materials & PO', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _labeledField(context, label: 'PO number', controller: _poNumberController),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _labeledField(
                    context,
                    label: 'Wave invoice number',
                    controller: _waveInvoiceNumberController,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Material lot',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: _labelColor(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      _materialLotPickerField(context),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _labeledField(
                    context,
                    label: 'Material source',
                    controller: _materialSourceController,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Material source vendor',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: _labelColor(context),
                  ),
                ),
                const SizedBox(height: 4),
                SupplierSearchField(
                  suppliers: _suppliers,
                  selectedSupplierId: _materialSourceVendorId,
                  selectedLabelFallback: _expandedMaterialVendorName(),
                  decoration: _dropdownDecoration(context),
                  onSupplierSelected: (id) => setState(() => _materialSourceVendorId = id),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _notesImagesCard(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 720;
    final notesBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Project notes', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        TextField(
          controller: _projectNotesController,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'Project notes…',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
    final imagesBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Project images', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        PartImagesPanel(
          recordId: _isNew ? null : (widget.job?.id as String?),
          collectionName: 'jobs',
          filenames: _partImages,
          fillHeight: !narrow,
          saveFirstHint: 'Save this job first to upload images or PDFs.',
          onFilenamesChanged: (list) => setState(() => _partImages = list),
        ),
      ],
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: narrow
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  notesBlock,
                  const SizedBox(height: 16),
                  imagesBlock,
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: notesBlock),
                  const SizedBox(width: 16),
                  Expanded(child: imagesBlock),
                ],
              ),
      ),
    );
  }

  Widget _sidebar(BuildContext context) {
    final quoteLabel = _linkedQuoteDisplayLabel();
    final expandCustomer = _record?.expand != null ? _expandData(_record.expand['customer']) : null;
    String customerSummary = '—';
    if (expandCustomer != null) {
      final co = '${expandCustomer['company'] ?? ''}'.trim();
      final na = '${expandCustomer['name'] ?? ''}'.trim();
      if (co.isNotEmpty) {
        customerSummary = na.isNotEmpty ? '$co · $na' : co;
      } else if (na.isNotEmpty) {
        customerSummary = na;
      }
    } else if (_customerNameController.text.trim().isNotEmpty) {
      customerSummary = _customerNameController.text.trim();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QuoteSidebarCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Job',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                  color: _labelColor(context),
                ),
              ),
              const SizedBox(height: 8),
              Text('Customer: $customerSummary', style: TextStyle(fontSize: 13, color: Colors.grey[800])),
              const SizedBox(height: 4),
              Text(
                'Linked quote: ${quoteLabel ?? '—'}',
                style: TextStyle(fontSize: 13, color: Colors.grey[800]),
              ),
              if (!_isNew && _record != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Created: ${_formatStamp(_record.created) ?? '—'}',
                  style: TextStyle(fontSize: 12, color: Colors.grey[700]),
                ),
              ],
            ],
          ),
        ),
        if (AuthService.instance.canSeeQuotes &&
            _quoteId != null &&
            _quoteId!.isNotEmpty) ...[
          const SizedBox(height: 12),
          QuoteSidebarSecondaryButton(
            label: 'Open quote',
            onPressed: _isSaving ? null : _openLinkedQuote,
          ),
        ],
        const SizedBox(height: 16),
        QuoteSidebarPrimaryButton(
          label: _isSaving ? 'Saving…' : 'Save',
          loading: _isSaving,
          onPressed: _isSaving ? null : _save,
        ),
        if (!_isNew) ...[
          const SizedBox(height: 8),
          QuoteSidebarSecondaryButton(
            label: 'Delete job',
            onPressed: _isSaving ? null : _confirmDelete,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _isNew
        ? 'New job'
        : (_jobNumberController.text.trim().isEmpty ? 'Job' : _jobNumberController.text.trim());

    if (_loading) {
      return WorkspaceScaffold(
        scaffoldKey: _scaffoldKey,
        appBar: AppBar(
          title: Text(title),
          backgroundColor: Theme.of(context).colorScheme.inversePrimary,
          leading: workspaceMenuLeading(context),
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final wide = MediaQuery.sizeOf(context).width >= kWorkspaceWideBreakpointPx;
    final body = _isNew
        ? _buildNewJobBody(context, wide: wide)
        : _buildExistingJobBody(context, wide: wide);

    return WorkspaceScaffold(
      scaffoldKey: _scaffoldKey,
      appBar: AppBar(
        title: _isNew ? Text(title) : null,
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        leading: workspaceMenuLeading(context),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: body,
      ),
    );
  }
}
