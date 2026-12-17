import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'material_form_icons.dart';
import 'material_stock_dialogs.dart';
import 'models.dart';
import 'pocketbase_service.dart';
import 'cad_glb_viewer.dart';
import 'quote_cad_analysis.dart';
import 'quote_calculations.dart';
import 'shelf_stock_match.dart';
import 'supplier_search_field.dart';

/// PocketBase stored `cad_files` name on a quote line (max 1; may include PB suffix).
String? quoteCadFilenameOf(Map<String, dynamic> item) {
  final raw = item['cad_files'];
  if (raw == null || raw == '') return null;
  if (raw is List) {
    for (final e in raw) {
      final s = e.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return null;
  }
  final s = raw.toString().trim();
  return s.isEmpty ? null : s;
}

/// Display name: original upload name when known, else stored PocketBase name.
String? quoteCadDisplayNameOf(Map<String, dynamic> item) {
  final original = '${item['cad_original_name'] ?? ''}'.trim();
  if (original.isNotEmpty) return original;
  return quoteCadFilenameOf(item);
}

/// Part-number suggestion from a CAD filename (strip path + extension).
String cadBasenameForPartNumber(String filename) {
  var name = filename.trim().replaceAll('\\', '/');
  final slash = name.lastIndexOf('/');
  if (slash >= 0) name = name.substring(slash + 1);
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  return name.trim();
}

String? quoteLineRecordIdOf(Map<String, dynamic> item) {
  final id = '${item['id'] ?? ''}'.trim();
  if (id.isEmpty || id.startsWith('tmp_')) return null;
  return id;
}

String formatCadFileBytes(dynamic raw) {
  final n = raw is num ? raw.toDouble() : double.tryParse('$raw');
  if (n == null || n <= 0) return '';
  if (n < 1024) return '${n.round()} B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Resolved material source for a quote line (falls back from vendor_supplied).
String quoteMaterialSourceOf(Map<String, dynamic> item) {
  final src = '${item['material_source'] ?? ''}'.trim();
  if (src == 'buy' || src == 'shop_stock' || src == 'customer_supplied') {
    return src;
  }
  if ('${item['vendor_supplied'] ?? ''}'.toLowerCase() == 'yes') {
    return 'customer_supplied';
  }
  return 'buy';
}

/// Strip persisted `Shelf: …` lines from a material note (shown via REM chip).
String quoteNoteWithoutShelfRef(String note) {
  final lines = note
      .split('\n')
      .map((l) => l.trimRight())
      .where((l) => l.trim().isNotEmpty && !l.trim().startsWith('Shelf:'))
      .toList();
  return lines.join('\n');
}

String? quoteShelfRefFromNote(String note) {
  for (final line in note.split('\n')) {
    final t = line.trim();
    if (t.startsWith('Shelf:')) {
      final ref = t.substring(6).trim();
      if (ref.isNotEmpty) return ref;
    }
  }
  return null;
}

/// Chip / save label from client shelf_* keys (or a full ref in code).
String? quoteShelfRefFromItem(Map<String, dynamic> item) {
  final code = '${item['shelf_piece_code'] ?? ''}'.trim();
  if (code.isEmpty) return null;
  final rem = item['shelf_piece_rem'];
  final lot = '${item['shelf_piece_lot'] ?? ''}'.trim();
  // Loaded-from-note refs are stored as the full display string in code alone.
  if (rem == null || rem == '') {
    return code;
  }
  double remN;
  if (rem is num) {
    remN = rem.toDouble();
  } else {
    remN = double.tryParse('$rem') ?? 0;
  }
  return [
    code,
    if (remN > 0) 'REM ${formatInchesValue(remN)}',
    if (lot.isNotEmpty) 'Lot $lot',
  ].join(' · ');
}

/// Persist shelf pick in material_note without showing it in the note field.
String quoteMaterialNoteForSave(Map<String, dynamic> item) {
  final note = quoteNoteWithoutShelfRef('${item['material_note'] ?? ''}');
  final ref = quoteShelfRefFromItem(item);
  if (ref == null || ref.isEmpty) return note;
  if (note.isEmpty) return 'Shelf: $ref';
  return 'Shelf: $ref\n$note';
}

class _QuoteSection extends StatefulWidget {
  final String title;
  final bool initiallyOpen;
  final Widget child;

  const _QuoteSection({
    required this.title,
    this.initiallyOpen = false,
    required this.child,
  });

  @override
  State<_QuoteSection> createState() => _QuoteSectionState();
}

class _QuoteSectionState extends State<_QuoteSection> {
  late bool _open;

  @override
  void initState() {
    super.initState();
    _open = widget.initiallyOpen;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Text(_open ? '▼' : '▶', style: TextStyle(color: Colors.grey[600])),
              ],
            ),
          ),
        ),
        if (_open) Padding(padding: const EdgeInsets.only(bottom: 12), child: widget.child),
        const Divider(height: 1),
      ],
    );
  }
}

/// One quote part / line item (DharmaCore `LineItemCard.jsx`).
class QuoteLineItemCard extends StatefulWidget {
  final Map<String, dynamic> lineItem;
  final Map<String, dynamic> quoteSettings;
  final Map<String, dynamic>? calculated;
  final List<dynamic> suppliers;
  /// Filtered for quote Buy (Materials category); falls back to [suppliers].
  final List<dynamic> materialSuppliers;
  final List<ShopMaterial> materials;
  final List<String> alloySuggestions;
  final int lineIndex;
  final Widget? dragHandle;
  final ValueChanged<Map<String, dynamic>> onChanged;
  final VoidCallback onDelete;
  final VoidCallback? onDuplicate;
  final VoidCallback? onAddPart;

  const QuoteLineItemCard({
    super.key,
    required this.lineItem,
    required this.quoteSettings,
    required this.calculated,
    required this.suppliers,
    this.materialSuppliers = const [],
    this.materials = const [],
    required this.alloySuggestions,
    required this.lineIndex,
    required this.onChanged,
    required this.onDelete,
    this.dragHandle,
    this.onDuplicate,
    this.onAddPart,
  });

  @override
  State<QuoteLineItemCard> createState() => _QuoteLineItemCardState();
}

class _QuoteLineItemCardState extends State<QuoteLineItemCard> {
  bool _detailsOpen = false;
  bool _cadUploading = false;
  bool _cadAnalyzing = false;
  bool _cadSectionOpen = true;
  bool _cadFeaturesOpen = false;

  static const _cadMaxBytes = 52428800; // 50 MB
  static const _cadExtensions = ['step', 'stp', 'x_t', 'x_b'];

  late final TextEditingController _partNumber;
  late final TextEditingController _partQty;
  late final TextEditingController _qpp;
  late final TextEditingController _usdCost;
  late final TextEditingController _materialCad;
  late final TextEditingController _shippingCad;
  late final TextEditingController _shippingUsd;
  late final TextEditingController _testingCost;
  late final TextEditingController _alloy;
  late final TextEditingController _stockSize;
  late final TextEditingController _pieces;
  late final TextEditingController _orderedLength;
  late final TextEditingController _materialNote;
  final List<TextEditingController> _toolCostCtrls = [];
  final List<TextEditingController> _toolDescCtrls = [];
  final List<FocusNode> _toolCostFocus = [];
  String? _toolingBoundKey;
  late final TextEditingController _programmingHrs;
  late final TextEditingController _setupHrs;
  late final TextEditingController _firstRunHrs;
  late final TextEditingController _productionHrs;
  late final TextEditingController _laborNote;
  late final TextEditingController _sub1Service;
  late final TextEditingController _sub1Cost;
  late final TextEditingController _sub1Shipping;
  late final TextEditingController _sub2Service;
  late final TextEditingController _sub2Cost;
  late final TextEditingController _sub2Shipping;
  late final TextEditingController _inspection;
  late final TextEditingController _packaging;
  late final TextEditingController _postShipping;
  late final TextEditingController _prevQuoteRef;

  late final FocusNode _usdCostFocus;
  late final FocusNode _shippingUsdFocus;
  late final FocusNode _materialCadFocus;
  late final FocusNode _shippingCadFocus;
  late final FocusNode _sub1CostFocus;
  late final FocusNode _sub1ShippingFocus;
  late final FocusNode _sub2CostFocus;
  late final FocusNode _sub2ShippingFocus;

  @override
  void initState() {
    super.initState();
    final item = widget.lineItem;
    _partNumber = TextEditingController(text: _str(item['part_number']));
    _partQty = TextEditingController(text: _numText(item['part_quantity']));
    _qpp = TextEditingController(text: _qppInitialText());
    _usdCost = TextEditingController(text: _numText(item['usd_cost']));
    _materialCad = TextEditingController(text: _materialCadInitialText());
    _shippingCad =
        TextEditingController(text: _numText(item['material_shipping_cost']));
    _shippingUsd =
        TextEditingController(text: _numText(item['usd_shipping_cost']));
    _testingCost = TextEditingController(text: _numText(item['testing_cost']));
    _alloy = TextEditingController(text: _str(item['alloy']));
    _stockSize = TextEditingController(text: _str(item['stock_size_per_part']));
    _stockSize.addListener(() {
      if (mounted) setState(() {});
    });
    _pieces = TextEditingController(text: _numText(item['pieces']));
    _orderedLength = TextEditingController(text: _str(item['ordered_length']));
    _materialNote = TextEditingController(
      text: quoteNoteWithoutShelfRef(_str(item['material_note'])),
    );
    _bindToolingFromItem(item, force: true);
    _programmingHrs =
        TextEditingController(text: _numText(item['programming_hours']));
    _setupHrs = TextEditingController(text: _numText(item['setup_hours']));
    _firstRunHrs =
        TextEditingController(text: _numText(item['first_run_hours']));
    _productionHrs =
        TextEditingController(text: _numText(item['production_hours_total']));
    _laborNote = TextEditingController(text: _str(item['labor_note']));
    _sub1Service =
        TextEditingController(text: _str(item['subcontractor_1_service']));
    _sub1Cost =
        TextEditingController(text: _numText(item['subcontractor_1_cost']));
    _sub1Shipping =
        TextEditingController(text: _numText(item['subcontractor_1_shipping']));
    _sub2Service =
        TextEditingController(text: _str(item['subcontractor_2_service']));
    _sub2Cost =
        TextEditingController(text: _numText(item['subcontractor_2_cost']));
    _sub2Shipping =
        TextEditingController(text: _numText(item['subcontractor_2_shipping']));
    _inspection =
        TextEditingController(text: _numText(item['inspection_cost']));
    _packaging = TextEditingController(text: _numText(item['packaging_cost']));
    _postShipping =
        TextEditingController(text: _numText(item['shipping_cost']));
    _prevQuoteRef =
        TextEditingController(text: _str(item['previous_quote_reference']));

    _usdCostFocus = FocusNode();
    _shippingUsdFocus = FocusNode();
    _materialCadFocus = FocusNode();
    _shippingCadFocus = FocusNode();
    _sub1CostFocus = FocusNode();
    _sub1ShippingFocus = FocusNode();
    _sub2CostFocus = FocusNode();
    _sub2ShippingFocus = FocusNode();
  }

  @override
  void didUpdateWidget(covariant QuoteLineItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Sync controllers from parent only when not focused (avoids reverse-typing).
    final item = widget.lineItem;
    _syncIfIdle(_partNumber, _str(item['part_number']));
    _syncIfIdle(_partQty, _numText(item['part_quantity']));
    if (!_usdCostFocus.hasFocus) {
      _syncIfIdle(_usdCost, _numText(item['usd_cost']));
    }
    if (!_materialCadFocus.hasFocus) {
      _syncIfIdle(_materialCad, _materialCadInitialText());
    }
    if (!_shippingCadFocus.hasFocus) {
      _syncIfIdle(_shippingCad, _numText(item['material_shipping_cost']));
    }
    if (!_shippingUsdFocus.hasFocus) {
      _syncIfIdle(_shippingUsd, _numText(item['usd_shipping_cost']));
    }
    _syncIfIdle(_testingCost, _numText(item['testing_cost']));
    _syncIfIdle(_alloy, _str(item['alloy']));
    _syncIfIdle(_stockSize, _str(item['stock_size_per_part']));
    _syncIfIdle(_pieces, _numText(item['pieces']));
    _syncIfIdle(_orderedLength, _str(item['ordered_length']));
    _syncIfIdle(
      _materialNote,
      quoteNoteWithoutShelfRef(_str(item['material_note'])),
    );
    _bindToolingFromItem(item);
    _syncIfIdle(_programmingHrs, _numText(item['programming_hours']));
    _syncIfIdle(_setupHrs, _numText(item['setup_hours']));
    _syncIfIdle(_firstRunHrs, _numText(item['first_run_hours']));
    _syncIfIdle(_productionHrs, _numText(item['production_hours_total']));
    _syncIfIdle(_laborNote, _str(item['labor_note']));
    _syncIfIdle(_sub1Service, _str(item['subcontractor_1_service']));
    if (!_sub1CostFocus.hasFocus) {
      _syncIfIdle(_sub1Cost, _numText(item['subcontractor_1_cost']));
    }
    if (!_sub1ShippingFocus.hasFocus) {
      _syncIfIdle(_sub1Shipping, _numText(item['subcontractor_1_shipping']));
    }
    _syncIfIdle(_sub2Service, _str(item['subcontractor_2_service']));
    if (!_sub2CostFocus.hasFocus) {
      _syncIfIdle(_sub2Cost, _numText(item['subcontractor_2_cost']));
    }
    if (!_sub2ShippingFocus.hasFocus) {
      _syncIfIdle(_sub2Shipping, _numText(item['subcontractor_2_shipping']));
    }
    _syncIfIdle(_inspection, _numText(item['inspection_cost']));
    _syncIfIdle(_packaging, _numText(item['packaging_cost']));
    _syncIfIdle(_postShipping, _numText(item['shipping_cost']));
    _syncIfIdle(_prevQuoteRef, _str(item['previous_quote_reference']));
  }

  void _syncIfIdle(TextEditingController c, String next) {
    if (c.text == next) return;
    c.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  @override
  void dispose() {
    _partNumber.dispose();
    _partQty.dispose();
    _qpp.dispose();
    _usdCost.dispose();
    _materialCad.dispose();
    _shippingCad.dispose();
    _shippingUsd.dispose();
    _testingCost.dispose();
    _alloy.dispose();
    _stockSize.dispose();
    _pieces.dispose();
    _orderedLength.dispose();
    _materialNote.dispose();
    _disposeToolingCtrls();
    _programmingHrs.dispose();
    _setupHrs.dispose();
    _firstRunHrs.dispose();
    _productionHrs.dispose();
    _laborNote.dispose();
    _sub1Service.dispose();
    _sub1Cost.dispose();
    _sub1Shipping.dispose();
    _sub2Service.dispose();
    _sub2Cost.dispose();
    _sub2Shipping.dispose();
    _inspection.dispose();
    _packaging.dispose();
    _postShipping.dispose();
    _prevQuoteRef.dispose();
    _usdCostFocus.dispose();
    _shippingUsdFocus.dispose();
    _materialCadFocus.dispose();
    _shippingCadFocus.dispose();
    _sub1CostFocus.dispose();
    _sub1ShippingFocus.dispose();
    _sub2CostFocus.dispose();
    _sub2ShippingFocus.dispose();
    super.dispose();
  }

  void _disposeToolingCtrls() {
    for (final c in _toolCostCtrls) {
      c.dispose();
    }
    for (final c in _toolDescCtrls) {
      c.dispose();
    }
    for (final f in _toolCostFocus) {
      f.dispose();
    }
    _toolCostCtrls.clear();
    _toolDescCtrls.clear();
    _toolCostFocus.clear();
  }

  String _toolCostText(dynamic v) {
    if (v == null) return '';
    if (v is String) return v;
    return _numText(v);
  }

  void _bindToolingFromItem(Map<String, dynamic> item, {bool force = false}) {
    final key = '${item['id'] ?? item['local_key'] ?? ''}';
    final rows = parseQuoteToolingLines(item);
    if (!force &&
        _toolingBoundKey == key &&
        _toolCostCtrls.length == rows.length) {
      for (var i = 0; i < rows.length; i++) {
        if (!_toolCostFocus[i].hasFocus) {
          _syncIfIdle(_toolCostCtrls[i], _toolCostText(rows[i]['cost']));
        }
        _syncIfIdle(_toolDescCtrls[i], _str(rows[i]['description']));
      }
      return;
    }
    _disposeToolingCtrls();
    _toolingBoundKey = key;
    for (final r in rows) {
      _toolCostCtrls.add(
        TextEditingController(text: _toolCostText(r['cost'])),
      );
      _toolDescCtrls.add(
        TextEditingController(text: _str(r['description'])),
      );
      _toolCostFocus.add(FocusNode());
    }
  }

  void _commitToolingFromControllers() {
    final rows = <Map<String, dynamic>>[
      for (var i = 0; i < _toolCostCtrls.length; i++)
        {
          'cost': _toolCostCtrls[i].text,
          'description': _toolDescCtrls[i].text,
        },
    ];
    _patch({
      'tooling_lines': rows,
      'tooling_total_cost': quoteRound2(sumQuoteToolingLines(rows)) ?? 0,
      'tooling_description': joinQuoteToolingDescriptions(rows),
    });
  }

  void _addToolingRow() {
    _toolCostCtrls.add(TextEditingController());
    _toolDescCtrls.add(TextEditingController());
    _toolCostFocus.add(FocusNode());
    setState(() {});
    _commitToolingFromControllers();
  }

  void _removeToolingRow(int index) {
    if (_toolCostCtrls.length <= 1) {
      _toolCostCtrls[0].clear();
      _toolDescCtrls[0].clear();
      _commitToolingFromControllers();
      return;
    }
    _toolCostCtrls.removeAt(index).dispose();
    _toolDescCtrls.removeAt(index).dispose();
    _toolCostFocus.removeAt(index).dispose();
    setState(() {});
    _commitToolingFromControllers();
  }

  void _patch(Map<String, dynamic> updates) {
    widget.onChanged({...widget.lineItem, ...updates});
  }

  ShopMaterial? _linkedMaterial(Map<String, dynamic> item) {
    final id = '${item['material'] ?? ''}'.trim();
    if (id.isEmpty || id == 'null') return null;
    for (final m in widget.materials) {
      if (m.id == id) return m;
    }
    return null;
  }

  void _setMaterialSource(String source) {
    final updates = <String, dynamic>{
      'material_source': source,
      'vendor_supplied': source == 'customer_supplied' ? 'yes' : 'no',
      if (source != 'buy') 'material_vendor': null,
    };
    if (source != 'shop_stock') {
      updates.addAll(_clearedShelfFields());
      _materialNote.text = updates['material_note'] as String? ?? '';
    } else {
      // Shop stock cuts from REM — ordered length is buy-only.
      updates['ordered_length'] = '';
      _orderedLength.text = '';
    }
    _patch(updates);
  }

  Map<String, dynamic> _clearedShelfFields() => {
        'shelf_piece_id': null,
        'shelf_piece_code': null,
        'shelf_piece_rem': null,
        'shelf_piece_lot': null,
        'material_note':
            quoteNoteWithoutShelfRef(_str(widget.lineItem['material_note'])),
      };

  String? _shelfRefFromItem(Map<String, dynamic> item) =>
      quoteShelfRefFromItem(item) ??
      quoteShelfRefFromNote(_str(item['material_note']));

  void _onAlloyTyped(String value) {
    final linked = _linkedMaterial(widget.lineItem);
    // Free-type one-off alloy: clear catalog link if text no longer matches grade.
    if (linked != null &&
        value.trim().toLowerCase() != linked.grade.trim().toLowerCase()) {
      final cleared = _clearedShelfFields();
      _materialNote.text = cleared['material_note'] as String? ?? '';
      _patch({
        'alloy': value,
        'material': null,
        ...cleared,
      });
      return;
    }
    _patch({'alloy': value});
  }

  void _onAlloyPicked(ShopMaterial m) {
    _alloy.text = m.grade;
    final stockEmpty = _str(widget.lineItem['stock_size_per_part']).isEmpty;
    final cleared = _clearedShelfFields();
    _materialNote.text = cleared['material_note'] as String? ?? '';
    _patch({
      'alloy': m.grade,
      'material': m.id,
      if (stockEmpty) 'stock_size_per_part': m.sizeLabel,
      // Catalog pick is not a shelf remnant pick.
      ...cleared,
    });
    if (stockEmpty) {
      _stockSize.text = m.sizeLabel;
    }
  }

  Future<void> _findOnShelf() async {
    final sizeQ = _stockSize.text.trim();
    if (sizeQ.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter stock size per part first, then Find on shelf.'),
        ),
      );
      return;
    }
    final orderedLen = double.tryParse(
      _orderedLength.text.trim().replaceAll(RegExp(r'[^0-9.]'), ''),
    );
    final pcs = int.tryParse(_pieces.text.trim()) ?? 1;
    final picked = await showFindShelfStockDialog(
      context,
      stockSizeQuery: sizeQ,
      alloyHint: _alloy.text.trim().isEmpty ? null : _alloy.text.trim(),
      // Fallback cut length when stock size is only cross-section (e.g. 1×4).
      minLengthIn: orderedLen,
      pieces: pcs < 1 ? 1 : pcs,
    );
    if (picked == null || !mounted) return;
    _applyShelfCandidate(picked);
  }

  void _applyShelfCandidate(ShelfStockCandidate c) {
    // Never overwrite stock_size_per_part — that is the blank the part needs.
    // Chip shows the REM; do not also stuff it into Material note.
    _alloy.text = c.material.grade;
    final note = quoteNoteWithoutShelfRef(_str(widget.lineItem['material_note']));
    _materialNote.text = note;

    _orderedLength.text = '';
    final updates = <String, dynamic>{
      'alloy': c.material.grade,
      'material': c.material.id,
      'material_source': 'shop_stock',
      'vendor_supplied': 'no',
      'material_vendor': null,
      'ordered_length': '',
      'shelf_piece_id': c.piece.id,
      'shelf_piece_code': materialLabelCodeForSticker(c.piece.labelCode),
      'shelf_piece_rem': c.piece.lengthIn,
      'shelf_piece_lot': (c.piece.heatLot ?? '').trim(),
      'material_note': note,
    };

    // Suggest material CAD cost only when empty.
    final cadEmpty = widget.lineItem['material_cost_cad'] == null ||
        widget.lineItem['material_cost_cad'] == '' ||
        widget.lineItem['material_cost_cad'] == 0;
    if (cadEmpty) {
      final need = parseSizeNumbers(_stockSize.text);
      final cut = neededLengthFromSize(need);
      final pcs = int.tryParse(_pieces.text.trim()) ?? 1;
      final inches = remNeededForCuts(
        cutLengthIn: cut,
        pieces: pcs < 1 ? 1 : pcs,
      );
      double? suggested;
      if (c.costPerInch != null && inches != null && inches > 0) {
        suggested = quoteRound2(c.costPerInch! * inches);
      } else if (c.lastUnitCost != null) {
        suggested = quoteRound2(c.lastUnitCost!);
      }
      if (suggested != null) {
        updates['material_cost_cad'] = suggested;
        _materialCad.text = _numText(suggested);
      }
    }

    _patch(updates);
  }

  void _clearShelfPick() {
    final cleared = _clearedShelfFields();
    _materialNote.text = cleared['material_note'] as String? ?? '';
    _patch(cleared);
  }

  Widget _alloyCatalogField(Map<String, dynamic> item) {
    return Autocomplete<ShopMaterial>(
      displayStringForOption: (m) => m.displayLabel,
      optionsBuilder: (textEditingValue) {
        final q = textEditingValue.text.trim().toLowerCase();
        if (q.isEmpty) {
          return widget.materials.take(40);
        }
        final sizeKey = normalizeSizeForSearch(q);
        return widget.materials.where((m) {
          return m.grade.toLowerCase().contains(q) ||
              sizeLabelMatchesQuery(m.sizeLabel, q) ||
              m.displayLabel.toLowerCase().contains(q) ||
              (sizeKey.isNotEmpty &&
                  normalizeSizeForSearch(m.displayLabel).contains(sizeKey)) ||
              materialFormLabel(m.form).toLowerCase().contains(q);
        }).take(40);
      },
      onSelected: _onAlloyPicked,
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        // Keep parent controller as source of truth when not focused.
        if (!focusNode.hasFocus && controller.text != _alloy.text) {
          controller.text = _alloy.text;
          controller.selection =
              TextSelection.collapsed(offset: controller.text.length);
        }
        return TextField(
          controller: controller,
          focusNode: focusNode,
          decoration: _dec('Alloy / material (type or pick catalog)'),
          onChanged: (v) {
            _alloy.text = v;
            _onAlloyTyped(v);
          },
          onSubmitted: (_) => onFieldSubmitted(),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final opts = options.toList();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240, maxWidth: 480),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: opts.length,
                itemBuilder: (context, index) {
                  final m = opts[index];
                  return ListTile(
                    dense: true,
                    title: Text(m.grade),
                    subtitle: Text(
                      '${materialFormLabel(m.form)} · ${m.sizeLabel}',
                    ),
                    onTap: () => onSelected(m),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  String _str(dynamic v) => v == null ? '' : v.toString();

  String _numText(dynamic v) {
    if (v == null || v == '') return '';
    if (v is num) {
      if (v == 0) return ''; // treat zero as empty for display (copied defaults)
      final d = v.toDouble();
      if (d == d.roundToDouble()) return '${d.toInt()}';
      return '$d';
    }
    final s = v.toString().trim();
    if (s.isEmpty || s == '0' || s == '0.0') return '';
    return s;
  }

  String _qppInitialText() {
    final item = widget.lineItem;
    if (item['quote_part_price_cad'] != null && item['quote_part_price_cad'] != '') {
      final r = quoteRound2(_num(item['quote_part_price_cad']));
      return r == null ? '' : '$r';
    }
    final calc = widget.calculated?['quoted_price_per_part_cad'];
    if (calc != null) return '$calc';
    return '';
  }

  String _materialCadInitialText() {
    final item = widget.lineItem;
    final calc = widget.calculated;
    final usdSet = item['usd_cost'] != null &&
        item['usd_cost'] != '' &&
        item['usd_cost'] != 0;
    final cadEmpty = item['material_cost_cad'] == null ||
        item['material_cost_cad'] == '' ||
        item['material_cost_cad'] == 0;
    if (usdSet && cadEmpty && calc?['material_actual_cost_cad'] != null) {
      return '${calc!['material_actual_cost_cad']}';
    }
    return _numText(item['material_cost_cad']);
  }

  double? _dollarFromInput(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final n = double.tryParse(raw.trim());
    if (n == null || n.isNaN) return null;
    return quoteRound2(n);
  }

  double get _exchangeRate =>
      double.tryParse(
          '${widget.quoteSettings['exchange_rate_usd_to_cad'] ?? 1.3}') ??
      1.3;

  void _onUsdMaterialChanged(String v) {
    final usd = _dollarFromInput(v);
    final cad = usd != null && _exchangeRate > 0
        ? quoteRound2(usd * _exchangeRate)
        : null;
    if (cad != null && !_materialCadFocus.hasFocus) {
      _syncIfIdle(_materialCad, '$cad');
    } else if (usd == null && !_materialCadFocus.hasFocus) {
      // leave CAD as-is if user cleared USD mid-edit of CAD
    }
    _patch({
      'usd_cost': usd ?? '',
      if (cad != null) 'material_cost_cad': cad,
    });
  }

  void _onUsdShippingChanged(String v) {
    final usd = _dollarFromInput(v);
    final cad = usd != null && _exchangeRate > 0
        ? quoteRound2(usd * _exchangeRate)
        : null;
    if (cad != null && !_shippingCadFocus.hasFocus) {
      _syncIfIdle(_shippingCad, '$cad');
    }
    _patch({
      'usd_shipping_cost': usd ?? '',
      if (cad != null) 'material_shipping_cost': cad,
    });
  }

  /// Match outlined dense fields (`_dec`) so chips/buttons align in a row.
  static const double _fieldControlHeight = 48;

  void _cadSnack(String msg, {bool success = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: success ? Colors.green : null,
      ),
    );
  }

  Future<void> _pickAndUploadCad({bool replace = false}) async {
    final recordId = quoteLineRecordIdOf(widget.lineItem);
    if (recordId == null) {
      _cadSnack('Save the quote first to upload CAD.');
      return;
    }

    final existing = quoteCadFilenameOf(widget.lineItem);
    if (!replace && existing != null) return;

    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: _cadExtensions,
    );
    if (files.isEmpty) return;

    final file = files.first;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      _cadSnack('File is empty.');
      return;
    }
    if (bytes.length > _cadMaxBytes) {
      _cadSnack('CAD file must be 50 MB or smaller.');
      return;
    }

    final name = _safeCadFilename(file.name);
    final partSuggestion = cadBasenameForPartNumber(name);
    final fillPartNumber = _str(widget.lineItem['part_number']).isEmpty &&
        partSuggestion.isNotEmpty;

    setState(() => _cadUploading = true);
    try {
      final pb = PocketBaseService().pb;
      final body = <String, dynamic>{
        'cad_file_bytes': bytes.length,
        'cad_original_name': name,
        if (fillPartNumber) 'part_number': partSuggestion,
      };
      final updated = await pb.collection('quote_line_items').update(
        recordId,
        body: body,
        files: [
          http.MultipartFile.fromBytes(
            'cad_files',
            bytes,
            filename: name,
          ),
        ],
      );
      final stored = quoteCadFilenameOf({
            'cad_files': updated.data['cad_files'],
          }) ??
          name;
      if (fillPartNumber) {
        _partNumber.text = partSuggestion;
      }
      _patch({
        'cad_files': stored,
        'cad_file_bytes': bytes.length,
        'cad_original_name': name,
        'cad_analysis': null,
        if (fillPartNumber) 'part_number': partSuggestion,
      });
      if (mounted) {
        setState(() {
          _detailsOpen = true;
          _cadSectionOpen = true;
          _cadUploading = false;
        });
        _cadSnack('CAD uploaded', success: true);
      }
      // Phase B: Toolpath measure helpers (non-blocking for upload success).
      await _analyzeCadBytes(Uint8List.fromList(bytes), name);
      return;
    } catch (e) {
      _cadSnack('CAD upload failed: $e');
    } finally {
      if (mounted) setState(() => _cadUploading = false);
    }
  }

  Future<void> _persistCadAnalysis(Map<String, dynamic> analysis) async {
    final recordId = quoteLineRecordIdOf(widget.lineItem);
    final encoded = encodeCadAnalysis(analysis);
    if (recordId != null) {
      try {
        await PocketBaseService().pb.collection('quote_line_items').update(
          recordId,
          body: {'cad_analysis': encoded},
        );
      } catch (e) {
        _cadSnack('Could not save analysis: $e');
      }
    }
    _patch({'cad_analysis': encoded});
  }

  Future<void> _analyzeCadBytes(Uint8List bytes, String filename) async {
    if (!mounted) return;
    setState(() => _cadAnalyzing = true);
    await _persistCadAnalysis({
      'status': 'running',
      'error': null,
    });
    try {
      final result = await PocketBaseService().analyzeCadViaToolpath(
        filename: filename,
        bytes: bytes,
      );
      if (result['success'] == true && result['data'] is Map) {
        final data = Map<String, dynamic>.from(result['data'] as Map);
        data['status'] = 'ok';
        data['analyzed_at'] = DateTime.now().toUtc().toIso8601String();
        // Keep fixture-down choice across re-analyze when still meaningful.
        final prevBottom = cadBottomDirectionOf(
          parseCadAnalysis(widget.lineItem['cad_analysis']),
        );
        if (prevBottom != null) {
          data['bottom_direction'] = prevBottom.toJson();
        }
        data['stock_suggest_in'] = cadStockSuggestOf(data);
        await _persistCadAnalysis(data);
        final stockEmpty =
            _str(widget.lineItem['stock_size_per_part']).trim().isEmpty;
        final suggest = cadStockSuggestOf(data);
        if (stockEmpty && suggest != null) {
          _stockSize.text = suggest;
          _patch({'stock_size_per_part': suggest});
        }
        if (mounted) {
          _cadSnack('CAD analyzed', success: true);
        }
      } else {
        final err = '${result['error'] ?? 'Analysis failed'}';
        await _persistCadAnalysis({
          'status': 'error',
          'error': err,
        });
        _cadSnack(err);
      }
    } catch (e) {
      await _persistCadAnalysis({
        'status': 'error',
        'error': '$e',
      });
      _cadSnack('Analysis failed: $e');
    } finally {
      if (mounted) setState(() => _cadAnalyzing = false);
    }
  }

  Future<void> _reanalyzeCad() async {
    final recordId = quoteLineRecordIdOf(widget.lineItem);
    final filename = quoteCadFilenameOf(widget.lineItem);
    final display = quoteCadDisplayNameOf(widget.lineItem) ?? filename;
    if (recordId == null || filename == null || display == null) {
      _cadSnack('Save the quote first to analyze CAD.');
      return;
    }
    try {
      final pb = PocketBaseService().pb;
      final record =
          await pb.collection('quote_line_items').getOne(recordId);
      final url = pb.files.getUrl(record, filename);
      final token = pb.authStore.token;
      final resp = await http.get(
        url,
        headers: {
          if (token.isNotEmpty) 'Authorization': token,
        },
      );
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
        _cadSnack('Could not download CAD for analysis (${resp.statusCode}).');
        return;
      }
      await _analyzeCadBytes(resp.bodyBytes, display);
    } catch (e) {
      _cadSnack('Re-analyze failed: $e');
    }
  }

  void _applySuggestedStock() {
    final analysis = parseCadAnalysis(widget.lineItem['cad_analysis']);
    final suggest = cadStockSuggestOf(analysis);
    if (suggest == null) return;
    _stockSize.text = suggest;
    _patch({'stock_size_per_part': suggest});
  }

  Future<void> _setCadBottomDirection(CadVec3? down) async {
    final current = parseCadAnalysis(widget.lineItem['cad_analysis']);
    if (current == null || cadAnalysisStatusOf(current) != 'ok') return;
    final prevSuggest = cadStockSuggestOf(current);
    final next = Map<String, dynamic>.from(current);
    if (down == null) {
      next.remove('bottom_direction');
    } else {
      next['bottom_direction'] = down.normalized().toJson();
    }
    final newSuggest = cadStockSuggestOf(next);
    next['stock_suggest_in'] = newSuggest;
    await _persistCadAnalysis(next);
    if (!mounted) return;

    // Keep the stock blank in sync when it was empty or matched the previous
    // suggest (so face picks don't leave a stale "5 x 1 x 7.5" applied).
    final currentStock = _str(widget.lineItem['stock_size_per_part']).trim();
    final wasApplied = prevSuggest != null &&
        cadStockSizeKey(currentStock) == cadStockSizeKey(prevSuggest);
    if (newSuggest != null && (currentStock.isEmpty || wasApplied)) {
      _stockSize.text = newSuggest;
      _patch({'stock_size_per_part': newSuggest});
    }

    final label = down == null ? 'Default' : cadDirectionLabel(down);
    _cadSnack('Fixture bottom: $label', success: true);
  }

  String _safeCadFilename(String? name) {
    final trimmed = (name ?? '').trim();
    if (trimmed.isNotEmpty) return trimmed;
    return 'part-${DateTime.now().millisecondsSinceEpoch}.step';
  }

  Future<void> _deleteCad() async {
    final recordId = quoteLineRecordIdOf(widget.lineItem);
    final filename = quoteCadFilenameOf(widget.lineItem);
    final display = quoteCadDisplayNameOf(widget.lineItem) ?? filename;
    if (recordId == null || filename == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove CAD file'),
        content: Text('Remove "$display" from this part?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await PocketBaseService().pb.collection('quote_line_items').update(
        recordId,
        body: {
          'cad_files-': filename,
          'cad_file_bytes': 0,
          'cad_original_name': '',
          'cad_analysis': '',
        },
      );
      _patch({
        'cad_files': null,
        'cad_file_bytes': null,
        'cad_original_name': null,
        'cad_analysis': null,
      });
      _cadSnack('CAD removed', success: true);
    } catch (e) {
      _cadSnack('Remove failed: $e');
    }
  }

  Widget _cadUploadIconButton({required bool hasFile}) {
    return SizedBox(
      width: _fieldControlHeight,
      height: _fieldControlHeight,
      child: IconButton(
        onPressed: _cadUploading
            ? null
            : () {
                if (hasFile) {
                  setState(() {
                    _detailsOpen = true;
                    _cadSectionOpen = true;
                  });
                } else {
                  _pickAndUploadCad();
                }
              },
        tooltip: hasFile ? 'CAD file attached' : 'Upload CAD',
        icon: _cadUploading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                hasFile ? Icons.view_in_ar : Icons.view_in_ar_outlined,
                color: hasFile ? Theme.of(context).colorScheme.primary : null,
              ),
      ),
    );
  }

  Widget _cadFactChip({
    required String label,
    required String value,
    bool expandWidth = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final box = Container(
      height: _fieldControlHeight,
      width: expandWidth ? double.infinity : null,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              height: 1.1,
              color: scheme.onSurfaceVariant,
            ),
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
    if (expandWidth) return box;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: box,
    );
  }

  /// Expandable Features summary + type breakdown (holes, pockets, …).
  Widget _cadFeaturesPanel({
    required String summary,
    required List<MapEntry<String, int>> types,
    required ColorScheme scheme,
  }) {
    return Material(
      color: scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: types.isEmpty
                ? null
                : () => setState(() => _cadFeaturesOpen = !_cadFeaturesOpen),
            child: SizedBox(
              height: _fieldControlHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Features',
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.1,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (types.isNotEmpty)
                      Icon(
                        _cadFeaturesOpen
                            ? Icons.expand_less
                            : Icons.expand_more,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (_cadFeaturesOpen && types.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final e in types)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              e.key,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Text(
                            '${e.value}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _cadAttachedSection(String displayName) {
    final sizeLabel = formatCadFileBytes(widget.lineItem['cad_file_bytes']);
    final analysis = parseCadAnalysis(widget.lineItem['cad_analysis']);
    final status = cadAnalysisStatusOf(analysis);
    final partSizeLabel = cadBboxInchesLabel(analysis);
    final featureCounts = cadFeatureCountsLabel(analysis);
    final stockSuggest = cadStockSuggestOf(analysis);
    final currentStock =
        _str(widget.lineItem['stock_size_per_part']).trim();
    final stockApplied = stockSuggest != null &&
        cadStockSizeKey(currentStock) == cadStockSizeKey(stockSuggest);
    final busy = _cadUploading || _cadAnalyzing;
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _cadSectionOpen = !_cadSectionOpen),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'CAD',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  _cadSectionOpen ? '▼' : '▶',
                  style: TextStyle(color: Colors.grey[600]),
                ),
              ],
            ),
          ),
        ),
        if (_cadSectionOpen)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.view_in_ar,
                      size: 20,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        sizeLabel.isEmpty
                            ? displayName
                            : '$displayName · $sizeLabel',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_cadAnalyzing || status == 'running')
                  Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Analyzing…',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  )
                else if (status == 'error') ...[
                  Text(
                    '${analysis?['error'] ?? 'Analysis failed'}',
                    style: TextStyle(color: scheme.error, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        onPressed: busy ? null : _reanalyzeCad,
                        child: const Text('Analyze'),
                      ),
                      IconButton(
                        onPressed: busy
                            ? null
                            : () => _pickAndUploadCad(replace: true),
                        tooltip: 'Replace CAD',
                        icon: const Icon(Icons.upload_file_outlined, size: 20),
                        visualDensity: VisualDensity.compact,
                      ),
                      IconButton(
                        onPressed: busy ? null : _deleteCad,
                        tooltip: 'Remove CAD',
                        icon: Icon(
                          Icons.delete_outline,
                          size: 20,
                          color: scheme.error,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ] else if (status == 'ok') ...[
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final partId = cadToolpathPartIdOf(analysis);
                      final sideBySide = constraints.maxWidth >= 560;
                      const railW = 220.0;
                      const gap = 12.0;
                      final selectedBottom = cadBottomDirectionOf(analysis);
                      final featureTypes = cadFeatureTypeEntries(analysis);

                      final railChildren = <Widget>[
                        if (partSizeLabel.isNotEmpty)
                          _cadFactChip(
                            label: 'Part size',
                            value: partSizeLabel,
                            expandWidth: true,
                          ),
                        if (stockSuggest != null) ...[
                          _cadFactChip(
                            label:
                                stockApplied ? 'Stock (applied)' : 'Stock',
                            value: stockSuggest,
                            expandWidth: true,
                          ),
                          if (!stockApplied)
                            SizedBox(
                              width: double.infinity,
                              height: _fieldControlHeight,
                              child: OutlinedButton.icon(
                                onPressed:
                                    busy ? null : _applySuggestedStock,
                                style: _fieldHeightOutlinedStyle,
                                icon: const Icon(
                                  Icons.inventory_2_outlined,
                                  size: 18,
                                ),
                                label: const Text('Apply stock'),
                              ),
                            ),
                        ],
                        if (featureCounts.isNotEmpty)
                          _cadFeaturesPanel(
                            summary: featureCounts,
                            types: featureTypes,
                            scheme: scheme,
                          ),
                        if (selectedBottom != null)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: busy
                                  ? null
                                  : () => _setCadBottomDirection(null),
                              child: const Text('Clear fixture'),
                            ),
                          ),
                        Row(
                          children: [
                            TextButton(
                              onPressed: busy ? null : _reanalyzeCad,
                              child: const Text('Re-analyze'),
                            ),
                            const Spacer(),
                            IconButton(
                              onPressed: busy
                                  ? null
                                  : () =>
                                      _pickAndUploadCad(replace: true),
                              tooltip: 'Replace CAD',
                              icon: const Icon(
                                Icons.upload_file_outlined,
                                size: 20,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            IconButton(
                              onPressed: busy ? null : _deleteCad,
                              tooltip: 'Remove CAD',
                              icon: Icon(
                                Icons.delete_outline,
                                size: 20,
                                color: scheme.error,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                      ];

                      final rail = SizedBox(
                        width: railW,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0;
                                i < railChildren.length;
                                i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              railChildren[i],
                            ],
                          ],
                        ),
                      );

                      if (partId == null) {
                        return Align(
                          alignment: Alignment.centerRight,
                          child: rail,
                        );
                      }

                      final viewer = CadGlbViewer(
                        key: ValueKey('cad-glb-$partId'),
                        meshUrl: cadToolpathMeshGlbUrl(partId),
                        fixtureDown: selectedBottom,
                        onFixtureFacePicked: busy
                            ? null
                            : (n) => _setCadBottomDirection(n),
                        stockSizeLabel: _stockSize.text.trim().isNotEmpty
                            ? _stockSize.text.trim()
                            : stockSuggest,
                        analysis: analysis,
                      );

                      if (sideBySide) {
                        // Height = rail only (no forced 4∶3). Width expands.
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: viewer),
                                const SizedBox(width: gap),
                                rail,
                              ],
                            ),
                          ),
                        );
                      }

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              height: 200,
                              child: viewer,
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: rail,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ] else
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        onPressed: busy ? null : _reanalyzeCad,
                        child: const Text('Analyze'),
                      ),
                      IconButton(
                        onPressed: busy
                            ? null
                            : () => _pickAndUploadCad(replace: true),
                        tooltip: 'Replace CAD',
                        icon: const Icon(Icons.upload_file_outlined, size: 20),
                        visualDensity: VisualDensity.compact,
                      ),
                      IconButton(
                        onPressed: busy ? null : _deleteCad,
                        tooltip: 'Remove CAD',
                        icon: Icon(
                          Icons.delete_outline,
                          size: 20,
                          color: scheme.error,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
              ],
            ),
          ),
        const Divider(height: 1),
      ],
    );
  }

  InputDecoration _dec(String label) => InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      );

  ButtonStyle get _fieldHeightOutlinedStyle => OutlinedButton.styleFrom(
        minimumSize: const Size(0, _fieldControlHeight),
        fixedSize: const Size.fromHeight(_fieldControlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );

  /// Chip sized to [_fieldControlHeight] so it lines up with `_dec` fields.
  Widget _fieldHeightChip({
    required Widget avatar,
    required String label,
    required VoidCallback onDeleted,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: _fieldControlHeight,
      child: Material(
        color: scheme.surfaceContainerHighest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: 10, right: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconTheme(
                data: IconThemeData(size: 16, color: scheme.onSurfaceVariant),
                child: avatar,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13,
                  color: scheme.onSurface,
                ),
              ),
              IconButton(
                onPressed: onDeleted,
                icon: const Icon(Icons.close, size: 18),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 32,
                ),
                tooltip: 'Remove',
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.lineItem;
    final calc = widget.calculated;

    Widget supplierSearch(String field, String label) {
      final current = _relationId(item[field]);
      final options = <dynamic>[...widget.suppliers];
      if (current != null && !options.any((s) => s.id == current)) {
        // Keep a stale selection visible if it fell out of the loaded list.
      }
      return SupplierSearchField(
        suppliers: options,
        selectedSupplierId: current,
        noneOptionLabel: '— Select —',
        decoration: _dec(label),
        onSupplierSelected: (id) => _patch({field: id}),
      );
    }

    /// Type-to-search material vendors (Materials-category filtered list).
    Widget materialSupplierSearch() {
      const field = 'material_vendor';
      final current = _relationId(item[field]);
      final base = widget.materialSuppliers.isNotEmpty
          ? widget.materialSuppliers
          : widget.suppliers;
      final options = <dynamic>[...base];
      if (current != null && !options.any((s) => s.id == current)) {
        for (final s in widget.suppliers) {
          if (s.id == current) {
            options.add(s);
            break;
          }
        }
      }
      return SupplierSearchField(
        suppliers: options,
        selectedSupplierId: current,
        noneOptionLabel: '— Select —',
        decoration: _dec('Material supplier'),
        onSupplierSelected: (id) => _patch({field: id}),
      );
    }

    // Label hint: marked-up material (cost×markup%, incl. testing) + shipping.
    // e.g. CAD 20 @ 30% + ship 10 → "Markup 26.00 + 10"
    final materialTotal = calc?['material_with_markup'];
    final shipCad = _num(item['material_shipping_cost']);
    String markupHint = '';
    if (materialTotal != null) {
      final marked = quoteRound2(_num(materialTotal) - shipCad) ?? 0;
      final markedText = formatQuoteMoney(marked);
      if (shipCad > 0) {
        markupHint = 'Markup $markedText + ${formatQuoteMoney(shipCad)}';
      } else if (marked > 0) {
        markupHint = 'Markup $markedText';
      }
    }
    final cadFilename = quoteCadFilenameOf(item);
    final cadDisplayName = quoteCadDisplayNameOf(item);
    final hasCad = cadFilename != null;

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final narrow = constraints.maxWidth < 640;
                final partLabel = Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    'Part ${widget.lineIndex + 1}',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Colors.grey[700],
                    ),
                  ),
                );
                final partNumberField = TextField(
                  controller: _partNumber,
                  decoration: _dec('Part number'),
                  onChanged: (v) => _patch({'part_number': v}),
                );
                final qtyField = TextField(
                  controller: _partQty,
                  decoration: _dec('Qty'),
                  keyboardType: TextInputType.number,
                  onChanged: (v) {
                    if (v.isEmpty) {
                      _patch({'part_quantity': null});
                      return;
                    }
                    final n = int.tryParse(v) ?? double.tryParse(v);
                    if (n != null && n >= 0) _patch({'part_quantity': n});
                  },
                );
                final qppField = TextField(
                  controller: _qpp,
                  decoration: _dec('QPP'),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (v) {
                    if (v.trim().isEmpty) {
                      _patch({'quote_part_price_cad': null});
                      return;
                    }
                    final n = double.tryParse(v);
                    if (n != null && n >= 0) {
                      _patch({'quote_part_price_cad': quoteRound2(n)});
                    }
                  },
                );
                final expandBtn = IconButton(
                  icon: Icon(
                      _detailsOpen ? Icons.expand_less : Icons.expand_more),
                  onPressed: () =>
                      setState(() => _detailsOpen = !_detailsOpen),
                  tooltip: _detailsOpen ? 'Hide details' : 'Show details',
                );
                final cadBtn = _cadUploadIconButton(hasFile: hasCad);

                if (narrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (widget.dragHandle != null) widget.dragHandle!,
                          partLabel,
                          const SizedBox(width: 12),
                          Expanded(child: partNumberField),
                          expandBtn,
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          SizedBox(width: 72, child: qtyField),
                          const SizedBox(width: 8),
                          Expanded(child: qppField),
                          const SizedBox(width: 4),
                          cadBtn,
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.dragHandle != null) widget.dragHandle!,
                    partLabel,
                    const SizedBox(width: 12),
                    Expanded(flex: 2, child: partNumberField),
                    const SizedBox(width: 8),
                    SizedBox(width: 72, child: qtyField),
                    const SizedBox(width: 8),
                    SizedBox(width: 100, child: qppField),
                    const SizedBox(width: 4),
                    cadBtn,
                    expandBtn,
                  ],
                );
              },
            ),
            if (_detailsOpen) ...[
              const SizedBox(height: 8),
              if (cadFilename != null)
                _cadAttachedSection(cadDisplayName ?? cadFilename),
              _QuoteSection(
                title: 'Materials',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Material source',
                      style: TextStyle(fontSize: 12, color: Colors.grey[700]),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final opt in const [
                          ('buy', 'Buy'),
                          ('shop_stock', 'Shop stock'),
                          ('customer_supplied', 'Customer supplied'),
                        ])
                          ChoiceChip(
                            label: Text(opt.$2),
                            selected: quoteMaterialSourceOf(item) == opt.$1,
                            onSelected: (_) => _setMaterialSource(opt.$1),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Builder(
                      builder: (context) {
                        final linked = _linkedMaterial(item);
                        final shelfRef = _shelfRefFromItem(item);
                        final findBtn = OutlinedButton.icon(
                          onPressed: _findOnShelf,
                          style: _fieldHeightOutlinedStyle,
                          icon: const Icon(
                            Icons.inventory_2_outlined,
                            size: 18,
                          ),
                          label: const Text('Find on shelf'),
                        );
                        // Alloy shares the same Expanded width as Stock+Pcs so
                        // their right edges line up; chips / Find sit outside.
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                children: [
                                  _alloyCatalogField(item),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: _stockSize,
                                          decoration:
                                              _dec('Stock size per part'),
                                          onChanged: (v) => _patch(
                                              {'stock_size_per_part': v}),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 72,
                                        child: TextField(
                                          controller: _pieces,
                                          decoration: _dec('Pcs'),
                                          keyboardType: TextInputType.number,
                                          onChanged: (v) {
                                            final n = int.tryParse(v);
                                            _patch({'pieces': n});
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            // Catalog chip sits snug after alloy; shelf + Find
                            // share the stock/Pcs row (may be wider than chip).
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (linked != null)
                                  _fieldHeightChip(
                                    avatar: const Icon(Icons.link, size: 16),
                                    label:
                                        '${materialFormLabel(linked.form)} · ${linked.sizeLabel}',
                                    onDeleted: () {
                                      final cleared = _clearedShelfFields();
                                      _materialNote.text =
                                          cleared['material_note'] as String? ??
                                              '';
                                      _patch({
                                        'material': null,
                                        ...cleared,
                                      });
                                    },
                                  )
                                else
                                  const SizedBox(height: _fieldControlHeight),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (shelfRef != null) ...[
                                      _fieldHeightChip(
                                        avatar: const Icon(
                                          Icons.inventory_2_outlined,
                                          size: 16,
                                        ),
                                        label: shelfRef,
                                        onDeleted: _clearShelfPick,
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    findBtn,
                                  ],
                                ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                    if (quoteMaterialSourceOf(item) != 'shop_stock') ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _orderedLength,
                        decoration: _dec('Ordered length'),
                        onChanged: (v) => _patch({'ordered_length': v}),
                      ),
                    ],
                    if (quoteMaterialSourceOf(item) == 'buy') ...[
                      const SizedBox(height: 8),
                      materialSupplierSearch(),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      'Cost',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.grey[700],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _materialCad,
                            focusNode: _materialCadFocus,
                            decoration: _dec(
                              markupHint.isEmpty
                                  ? 'Actual cost (CAD)'
                                  : 'Actual cost (CAD)  $markupHint',
                            ),
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                    decimal: true),
                            onChanged: (v) {
                              if (v.trim().isEmpty) {
                                _patch({'material_cost_cad': null});
                              } else {
                                final n = double.tryParse(v);
                                if (n != null) {
                                  _patch({
                                    'material_cost_cad': quoteRound2(n),
                                  });
                                }
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _usdCost,
                            focusNode: _usdCostFocus,
                            decoration: _dec('Actual cost (USD)'),
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                    decimal: true),
                            onChanged: _onUsdMaterialChanged,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _shippingCad,
                            focusNode: _shippingCadFocus,
                            decoration: _dec('Shipping (CAD)'),
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                    decimal: true),
                            onChanged: (v) => _patch({
                              'material_shipping_cost':
                                  _dollarFromInput(v) ?? '',
                            }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _shippingUsd,
                            focusNode: _shippingUsdFocus,
                            decoration: _dec('Shipping (USD)'),
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                    decimal: true),
                            onChanged: _onUsdShippingChanged,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _materialNote,
                      decoration: _dec('Material note'),
                      onChanged: (v) => _patch({
                        // Keep any saved Shelf: line out of the editable note.
                        'material_note': quoteNoteWithoutShelfRef(v),
                      }),
                    ),
                  ],
                ),
              ),
              _QuoteSection(
                title: 'Tooling',
                child: Column(
                  children: [
                    for (var i = 0; i < _toolCostCtrls.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 120,
                            child: TextField(
                              controller: _toolCostCtrls[i],
                              focusNode: _toolCostFocus[i],
                              decoration: _dec(i == 0 ? 'Cost' : 'Cost'),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              onChanged: (_) =>
                                  _commitToolingFromControllers(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _toolDescCtrls[i],
                              decoration: _dec('Description'),
                              onChanged: (_) =>
                                  _commitToolingFromControllers(),
                            ),
                          ),
                          if (i == _toolCostCtrls.length - 1) ...[
                            const SizedBox(width: 4),
                            SizedBox(
                              height: _fieldControlHeight,
                              width: _fieldControlHeight,
                              child: IconButton(
                                tooltip: 'Add tooling line',
                                onPressed: _addToolingRow,
                                icon: const Icon(Icons.add),
                              ),
                            ),
                          ],
                          if (_toolCostCtrls.length > 1) ...[
                            const SizedBox(width: 4),
                            SizedBox(
                              height: _fieldControlHeight,
                              width: _fieldControlHeight,
                              child: IconButton(
                                tooltip: 'Remove tooling line',
                                onPressed: () => _removeToolingRow(i),
                                icon: const Icon(Icons.remove),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              _QuoteSection(
                title: 'Labor',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _programmingHrs,
                            decoration: _dec('Programming (hrs)'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) => _patch({
                              'programming_hours': v.isEmpty ? null : v,
                            }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _setupHrs,
                            decoration: _dec('Setup (hrs)'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) => _patch({
                              'setup_hours': v.isEmpty ? null : v,
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _firstRunHrs,
                            decoration: _dec('First run (hrs)'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) => _patch({
                              'first_run_hours': v.isEmpty ? null : v,
                            }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _productionHrs,
                            decoration: _dec('Production total (hrs)'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) => _patch({
                              'production_hours_total': v.isEmpty ? null : v,
                            }),
                          ),
                        ),
                      ],
                    ),
                    if (calc != null && calc['labor_cost'] != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '→ Labor total: \$${formatQuoteMoney(_num(calc['labor_cost']))}',
                          style:
                              TextStyle(color: Colors.grey[700], fontSize: 13),
                        ),
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _laborNote,
                      decoration: _dec('Note'),
                      maxLines: 2,
                      onChanged: (v) => _patch({'labor_note': v}),
                    ),
                  ],
                ),
              ),
              _QuoteSection(
                title: 'Subcontractors',
                child: Column(
                  children: [
                    supplierSearch('subcontractor_1', 'Subcontractor 1'),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _sub1Service,
                      decoration: _dec('Service'),
                      onChanged: (v) =>
                          _patch({'subcontractor_1_service': v}),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _sub1Cost,
                            focusNode: _sub1CostFocus,
                            decoration: _dec('Cost'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) =>
                                _patch({'subcontractor_1_cost': v}),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _sub1Shipping,
                            focusNode: _sub1ShippingFocus,
                            decoration: _dec('Shipping'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) =>
                                _patch({'subcontractor_1_shipping': v}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    supplierSearch('subcontractor_2', 'Subcontractor 2'),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _sub2Service,
                      decoration: _dec('Service'),
                      onChanged: (v) =>
                          _patch({'subcontractor_2_service': v}),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _sub2Cost,
                            focusNode: _sub2CostFocus,
                            decoration: _dec('Cost'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) =>
                                _patch({'subcontractor_2_cost': v}),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _sub2Shipping,
                            focusNode: _sub2ShippingFocus,
                            decoration: _dec('Shipping'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) =>
                                _patch({'subcontractor_2_shipping': v}),
                          ),
                        ),
                      ],
                    ),
                    if (calc != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          () {
                            final base = _num(calc['subcontractor_1_base']) +
                                _num(calc['subcontractor_2_base']);
                            final sell = _num(calc['subcontractor_1_total']) +
                                _num(calc['subcontractor_2_total']);
                            final markup = sell - base;
                            if (markup.abs() < 0.005) {
                              return '→ Subcontractor total: \$${formatQuoteMoney(sell)}';
                            }
                            return '→ Subcontractor total: \$${formatQuoteMoney(base)} + \$${formatQuoteMoney(markup)} markup = \$${formatQuoteMoney(sell)}';
                          }(),
                          style:
                              TextStyle(color: Colors.grey[700], fontSize: 13),
                        ),
                      ),
                  ],
                ),
              ),
              _QuoteSection(
                title: 'Post-processing',
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _inspection,
                            decoration: _dec('Inspection'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) => _patch({
                              'inspection_cost': _dollarFromInput(v) ?? '',
                            }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _packaging,
                            decoration: _dec('Packaging'),
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (v) => _patch({
                              'packaging_cost': _dollarFromInput(v) ?? '',
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _postShipping,
                      decoration: _dec('Shipping'),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (v) => _patch({
                        'shipping_cost': _dollarFromInput(v) ?? '',
                      }),
                    ),
                  ],
                ),
              ),
              _QuoteSection(
                title: 'Reference',
                child: TextField(
                  controller: _prevQuoteRef,
                  decoration: _dec('Previous quote reference'),
                  onChanged: (v) => _patch({'previous_quote_reference': v}),
                ),
              ),
            ],
            const Divider(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (calc != null)
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        // Final markup % is a quote-level sell nudge: show it on
                        // Total / Per part so it can be rounded into QPP. QPP
                        // itself stays the typed final sell price (no 2nd %).
                        final finalPct = _num(
                          widget.quoteSettings['final_markup_percent'],
                        );
                        final factor =
                            finalPct > 0 ? (1 + finalPct / 100) : 1.0;
                        final totalCad =
                            _num(calc['line_total_cad']) * factor;
                        final perCad =
                            _num(calc['price_per_part_cad']) * factor;
                        final perUsd =
                            _num(calc['price_per_part_usd']) * factor;
                        final pctLabel = finalPct > 0
                            ? ' (+${finalPct.toStringAsFixed(0)}%)'
                            : '';
                        final hasQpp = _str(
                          widget.lineItem['quote_part_price_cad'],
                        ).isNotEmpty;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Total (CAD)$pctLabel: \$${formatQuoteMoney(totalCad)}',
                              style: const TextStyle(fontSize: 13),
                            ),
                            Text(
                              'Per part (CAD)$pctLabel: \$${formatQuoteMoney(perCad)} | '
                              'Per part (USD): \$${formatQuoteMoney(perUsd)}',
                              style: const TextStyle(fontSize: 13),
                            ),
                            if (hasQpp)
                              Text(
                                'QPP / Quoted (CAD): \$${formatQuoteMoney(_num(calc['quoted_price_per_part_cad']))} | '
                                'Quoted (USD): \$${formatQuoteMoney(_num(calc['quoted_price_per_part_usd']))}',
                                style: const TextStyle(fontSize: 13),
                              ),
                          ],
                        );
                      },
                    ),
                  )
                else
                  const Spacer(),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.onAddPart != null)
                      IconButton(
                        onPressed: widget.onAddPart,
                        tooltip: 'Add part',
                        icon: const Icon(Icons.add),
                      ),
                    if (widget.onDuplicate != null)
                      IconButton(
                        onPressed: widget.onDuplicate,
                        tooltip: 'Duplicate part',
                        icon: const Icon(Icons.copy_outlined),
                      ),
                    IconButton(
                      onPressed: widget.onDelete,
                      tooltip: 'Delete part',
                      icon: Icon(
                        Icons.delete_outline,
                        color: Colors.red[700],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String? _relationId(dynamic v) {
    if (v == null || v.toString().isEmpty) return null;
    if (v is String) return v;
    if (v is Map && v['id'] != null) return v['id'].toString();
    return v.toString();
  }

  double _num(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse('$v') ?? 0;
  }
}
