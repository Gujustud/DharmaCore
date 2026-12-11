import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'add_purchase_screen.dart';
import 'drawer_behavior.dart';
import 'list_toolbar_widgets.dart';
import 'material_form_icons.dart';
import 'material_merge_dialog.dart';
import 'material_size_parse.dart';
import 'material_stock_dialogs.dart';
import 'models.dart';
import 'pocketbase_service.dart';
import 'shop_material_editor.dart';
import 'ui_breakpoints.dart';
import 'vendor_part_links.dart';
import 'workspace_layout.dart';
import 'workspace_scaffold.dart';

/// Material catalog and purchase history by grade / form / size.
class MaterialHistoryScreen extends StatefulWidget {
  const MaterialHistoryScreen({super.key});

  @override
  State<MaterialHistoryScreen> createState() => _MaterialHistoryScreenState();
}

class _MaterialHistoryScreenState extends State<MaterialHistoryScreen>
    with AutoOpenDrawerMixin {
  /// Matches the piece-row Cut control width so Add stock can share its left edge.
  static const double _pieceCutButtonWidth = 72;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final _searchController = TextEditingController();

  List<ShopMaterial> _materials = [];
  List<ShopMaterial> _filtered = [];
  /// materialId → distinct heat/lot values from purchase lines.
  Map<String, List<String>> _lotsByMaterialId = {};
  /// materialId → sticker / label codes from material_pieces (search).
  Map<String, List<String>> _labelCodesByMaterialId = {};
  /// Materials with at least one on-shelf piece (length > 0).
  Set<String> _onShelfMaterialIds = {};
  bool _onShelfIdsUnavailable = false;
  bool _inStockOnly = false;
  /// Materials with purchase lines still waiting to be received (from cutoff).
  Set<String> _pendingReceiveMaterialIds = {};
  bool _toStockOnly = false;
  ShopMaterial? _selected;
  List<dynamic> _historyRecords = [];
  List<MaterialPiece> _pieces = [];
  bool _piecesUnavailable = false;
  /// Selected on-shelf piece ids for bulk "use for job".
  final Set<String> _selectedPieceIds = {};
  /// When search matched a lot, highlight that heat/lot in the history panel.
  String? _highlightHeatLot;
  bool _loading = true;
  bool _loadingHistory = false;

  @override
  GlobalKey<ScaffoldState> get scaffoldKey => _scaffoldKey;

  @override
  void initState() {
    super.initState();
    _loadMaterials();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadMaterials() async {
    setState(() => _loading = true);
    try {
      final pb = PocketBaseService();
      final materialsFuture = pb.getMaterials();
      final lotsFuture = pb.getMaterialHeatLotsByMaterialId();
      final labelCodesFuture = pb.getMaterialLabelCodesByMaterialId();
      final pendingReceiveFuture = pb.getMaterialIdsPendingReceiveStock(
        fromDate: kReceiveStockFromDate,
      );
      Set<String> onShelfIds = {};
      var onShelfUnavailable = false;
      Map<String, List<String>> labelCodes = {};
      try {
        onShelfIds = await pb.getOnShelfMaterialIds();
      } catch (_) {
        // material_pieces may not exist on this host yet.
        onShelfUnavailable = true;
      }
      try {
        labelCodes = await labelCodesFuture;
      } catch (_) {
        // Same collection; leave codes empty so search still works on grade/size/lot.
        labelCodes = {};
      }
      final records = await materialsFuture;
      final lots = await lotsFuture;
      final pendingReceive = await pendingReceiveFuture;
      final list = records.map(ShopMaterial.fromRecord).toList();
      setState(() {
        _materials = list;
        _lotsByMaterialId = lots;
        _labelCodesByMaterialId = labelCodes;
        _onShelfMaterialIds = onShelfIds;
        _onShelfIdsUnavailable = onShelfUnavailable;
        _pendingReceiveMaterialIds = pendingReceive;
        if (onShelfUnavailable) _inStockOnly = false;
        if (pendingReceive.isEmpty) _toStockOnly = false;
        _syncFilter(_searchController.text);
        // Refresh selected if it still exists.
        if (_selected != null) {
          final id = _selected!.id;
          ShopMaterial? still;
          for (final m in list) {
            if (m.id == id) {
              still = m;
              break;
            }
          }
          _selected = still;
        }
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error loading materials: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _refreshOnShelfIds() async {
    if (_onShelfIdsUnavailable) return;
    final pb = PocketBaseService();
    try {
      final ids = await pb.getOnShelfMaterialIds();
      if (!mounted) return;
      setState(() {
        _onShelfMaterialIds = ids;
        _syncFilter(_searchController.text);
      });
    } catch (_) {
      // Keep previous snapshot; detail pane still refreshes from pieces.
    }
    try {
      final codes = await pb.getMaterialLabelCodesByMaterialId();
      if (!mounted) return;
      setState(() {
        _labelCodesByMaterialId = codes;
        _syncFilter(_searchController.text);
      });
    } catch (_) {
      // Keep previous sticker index.
    }
  }

  Future<void> _refreshPendingReceiveIds() async {
    try {
      final ids = await PocketBaseService().getMaterialIdsPendingReceiveStock(
        fromDate: kReceiveStockFromDate,
      );
      if (!mounted) return;
      setState(() {
        _pendingReceiveMaterialIds = ids;
        if (ids.isEmpty) _toStockOnly = false;
        _syncFilter(_searchController.text);
      });
    } catch (_) {}
  }

  List<String> _lotsFor(ShopMaterial m) =>
      _lotsByMaterialId[m.id] ?? const <String>[];

  List<String> _labelCodesFor(ShopMaterial m) =>
      _labelCodesByMaterialId[m.id] ?? const <String>[];

  String? _firstMatchingLot(ShopMaterial m, String queryLower) {
    if (queryLower.isEmpty) return null;
    for (final lot in _lotsFor(m)) {
      if (lot.toLowerCase().contains(queryLower)) return lot;
    }
    return null;
  }

  bool _materialMatchesLabelCode(ShopMaterial m, String query) {
    return _labelCodesFor(m).any(
      (code) => materialLabelCodeMatchesQuery(code, query),
    );
  }

  void _syncFilter(String query) {
    final q = query.trim().toLowerCase();
    Iterable<ShopMaterial> source = _materials;
    if (_inStockOnly && !_onShelfIdsUnavailable) {
      source = source.where((m) => _onShelfMaterialIds.contains(m.id));
    }
    if (_toStockOnly) {
      source = source.where((m) => _pendingReceiveMaterialIds.contains(m.id));
    }
    if (q.isEmpty) {
      _filtered = source.toList();
      _highlightHeatLot = null;
      return;
    }
    _filtered = source.where((m) {
      if (m.grade.toLowerCase().contains(q) ||
          m.form.toLowerCase().contains(q) ||
          materialFormLabel(m.form).toLowerCase().contains(q) ||
          sizeLabelMatchesQuery(m.sizeLabel, q) ||
          m.displayLabel.toLowerCase().contains(q) ||
          normalizeSizeForSearch(m.displayLabel).contains(
                normalizeSizeForSearch(q),
              )) {
        return true;
      }
      if (_lotsFor(m).any((lot) => lot.toLowerCase().contains(q))) {
        return true;
      }
      return _materialMatchesLabelCode(m, query);
    }).toList();
    String? highlight;
    for (final m in _filtered) {
      highlight = _firstMatchingLot(m, q);
      if (highlight != null) break;
    }
    _highlightHeatLot = highlight;
  }

  void _applyFilter(String query) {
    setState(() => _syncFilter(query));
  }

  void _toggleInStockOnly() {
    if (_onShelfIdsUnavailable) return;
    setState(() {
      _inStockOnly = !_inStockOnly;
      if (_inStockOnly) _toStockOnly = false;
      _syncFilter(_searchController.text);
    });
  }

  void _activateToStockFilter() {
    if (_pendingReceiveMaterialIds.isEmpty) return;
    setState(() {
      _toStockOnly = true;
      _inStockOnly = false;
      _syncFilter(_searchController.text);
    });
    // Jump to the first material that needs receiving.
    if (_filtered.isNotEmpty) {
      _selectMaterial(_filtered.first);
    }
  }

  void _clearToStockFilter() {
    setState(() {
      _toStockOnly = false;
      _syncFilter(_searchController.text);
    });
  }

  Future<void> _selectMaterial(ShopMaterial m) async {
    final q = _searchController.text.trim().toLowerCase();
    final matchedLot = _firstMatchingLot(m, q);
    setState(() {
      _selected = m;
      _highlightHeatLot = matchedLot;
      _loadingHistory = true;
      _historyRecords = [];
      _pieces = [];
      _piecesUnavailable = false;
      _selectedPieceIds.clear();
    });
    try {
      final pb = PocketBaseService();
      final historyFuture = pb.getPurchaseItemsByMaterial(m.id);
      List<MaterialPiece> pieces = [];
      var piecesUnavailable = false;
      try {
        final pieceRecords =
            await pb.getMaterialPiecesForMaterial(m.id, onShelfOnly: false);
        pieces = pieceRecords.map(MaterialPiece.fromRecord).toList();
      } catch (_) {
        // Migration may not be applied on this host yet.
        piecesUnavailable = true;
      }
      final records = await historyFuture;
      if (!mounted) return;
      setState(() {
        _historyRecords = records;
        _pieces = pieces;
        _piecesUnavailable = piecesUnavailable;
        _loadingHistory = false;
        _prunePieceSelection();
      });
    } catch (e) {
      setState(() => _loadingHistory = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error loading history: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  List<MaterialPiece> get _onShelfPieces =>
      _pieces.where((p) => p.isOnShelf && p.lengthIn > 0).toList();

  List<MaterialPiece> get _selectedOnShelfPieces => _onShelfPieces
      .where((p) => _selectedPieceIds.contains(p.id))
      .toList();

  void _prunePieceSelection() {
    final valid = _onShelfPieces.map((p) => p.id).toSet();
    _selectedPieceIds.removeWhere((id) => !valid.contains(id));
  }

  void _togglePieceSelected(String pieceId, bool? selected) {
    setState(() {
      if (selected == true) {
        _selectedPieceIds.add(pieceId);
      } else {
        _selectedPieceIds.remove(pieceId);
      }
    });
  }

  void _selectAllOnShelf() {
    setState(() {
      _selectedPieceIds
        ..clear()
        ..addAll(_onShelfPieces.map((p) => p.id));
    });
  }

  void _clearPieceSelection() {
    setState(() => _selectedPieceIds.clear());
  }

  /// Purchase lines that still have pieces left to receive onto the shelf.
  List<_PurchaseReceiveCandidate> get _purchasesToStock {
    if (_piecesUnavailable) return const [];
    final linkedCount = <String, int>{};
    for (final p in _pieces) {
      final id = (p.purchaseItemId ?? '').trim();
      if (id.isEmpty) continue;
      linkedCount[id] = (linkedCount[id] ?? 0) + 1;
    }
    final out = <_PurchaseReceiveCandidate>[];
    for (final record in _historyRecords) {
      final item = PurchaseItem.fromRecord(record);
      if (item.lineType != 'material') continue;
      final ordered = item.quantity.round();
      if (ordered <= 0) continue;
      final have = linkedCount[item.id] ?? 0;
      final remaining = ordered - have;
      if (remaining <= 0) continue;

      final purchaseData = _expandFirst(record.expand, 'purchase');
      DateTime? date;
      final rawDate = purchaseData?['purchase_date'];
      if (rawDate != null) {
        date = DateTime.tryParse(rawDate.toString());
      }
      // Historical POs: do not nag to stock (metal usually long gone).
      if (!purchaseDateEligibleForReceiveStock(date)) continue;

      String supplier = '';
      try {
        final p = record.expand?['purchase'];
        final purchaseRec = (p is List && p.isNotEmpty) ? p.first : p;
        final supplierData = _expandFirst(purchaseRec?.expand, 'supplier');
        supplier = (supplierData?['company_name'] ?? '').toString().trim();
      } catch (_) {}

      out.add(
        _PurchaseReceiveCandidate(
          item: item,
          remainingQty: remaining,
          purchaseDate: date,
          supplierName: supplier,
        ),
      );
    }
    return out;
  }

  String _onHandSummary() {
    final onShelf = _onShelfPieces;
    if (onShelf.isEmpty) return 'Empty';
    final total = onShelf.fold<double>(0, (sum, p) => sum + p.lengthIn);
    final pcs = onShelf.length;
    final totalLabel = '${formatInchesValue(total)} in';
    if (pcs == 1) return '$totalLabel in 1 piece';
    return '$totalLabel across $pcs pieces';
  }

  Map<String, dynamic>? _expandFirst(dynamic expand, String key) {
    if (expand == null) return null;
    try {
      final v = expand[key];
      if (v is List && v.isNotEmpty) {
        return v.first.data as Map<String, dynamic>?;
      }
      if (v != null && v.data != null) {
        return v.data as Map<String, dynamic>?;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _openPurchase(String purchaseId) async {
    try {
      final record = await PocketBaseService().getPurchase(purchaseId);
      final purchase = Purchase.fromRecord(record);
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => AddPurchaseScreen(purchase: purchase),
        ),
      );
      if (_selected != null) await _selectMaterial(_selected!);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not open purchase: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _editMaterial(ShopMaterial material) async {
    final result = await showShopMaterialEditor(
      context,
      existing: material,
    );
    if (result == null) return;
    await _loadMaterials();
    if (!mounted) return;
    await _selectMaterial(result.material);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Material updated'),
        backgroundColor: Colors.green,
      ),
    );
  }

  Future<void> _mergeMaterial(ShopMaterial material) async {
    final survivor = await showMaterialMergeDialog(
      context,
      source: material,
      catalog: _materials,
    );
    if (survivor == null) return;
    await _loadMaterials();
    if (!mounted) return;
    await _selectMaterial(survivor);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Merged into ${survivor.displayLabel}'),
        backgroundColor: Colors.green,
      ),
    );
  }

  Future<void> _deleteMaterial(ShopMaterial material) async {
    // Refresh link count so we don't delete something in use.
    List<dynamic> linked = [];
    try {
      linked =
          await PocketBaseService().getPurchaseItemsByMaterial(material.id);
    } catch (_) {}

    var pieceCount = 0;
    try {
      final pieces = await PocketBaseService()
          .getMaterialPiecesForMaterial(material.id);
      pieceCount = pieces.length;
    } catch (_) {}

    if (linked.isNotEmpty || pieceCount > 0) {
      if (!mounted) return;
      final reasons = <String>[];
      if (linked.isNotEmpty) {
        reasons.add(
          '${linked.length} purchase line${linked.length == 1 ? '' : 's'}',
        );
      }
      if (pieceCount > 0) {
        reasons.add(
          '$pieceCount stock piece${pieceCount == 1 ? '' : 's'}',
        );
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cannot delete'),
          content: Text(
            '“${material.displayLabel}” is used by ${reasons.join(' and ')}. '
            'Remove those first, or edit this material instead.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete material?'),
        content: Text(
          'Delete “${material.displayLabel}” from the catalog?\n\n'
          'This only removes the catalog entry. It is not linked to any purchase or stock.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await PocketBaseService().deleteMaterial(material.id);
      if (!mounted) return;
      setState(() {
        if (_selected?.id == material.id) {
          _selected = null;
          _historyRecords = [];
          _pieces = [];
          _piecesUnavailable = false;
        }
      });
      await _loadMaterials();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Material deleted'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error deleting material: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _createMaterial() async {
    final result = await showShopMaterialEditor(context);
    if (result == null) return;
    await _loadMaterials();
    if (!mounted) return;
    await _selectMaterial(result.material);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Material created'),
        backgroundColor: Colors.green,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final titleStyle =
        textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600);
    final muted =
        textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final width = MediaQuery.sizeOf(context).width;
    final isNarrow = width < 700;
    // Same as Purchases: split only when wide AND a detail selection is open.
    final usePanel = width >= kWorkspaceWideBreakpointPx;
    final panelOpen = _selected != null;

    Widget buildToolbar({required bool stacked}) {
      final search = InventoryListSearchField(
        controller: _searchController,
        hintText: 'Search grade, size, heat/lot, or sticker…',
        onChanged: _applyFilter,
        decoration: inventoryListSearchDecoration(
          context,
          hintText: 'Search grade, size, heat/lot, or sticker…',
        ).copyWith(
          suffixIcon: _searchController.text.isNotEmpty
              ? inventoryListSearchClearButton(
                  onPressed: () {
                    _searchController.clear();
                    _applyFilter('');
                  },
                )
              : null,
        ),
      );
      Widget filterChip({
        required String label,
        required bool selected,
        required VoidCallback onPressed,
      }) {
        return SizedBox(
          height: kListToolbarControlHeight,
          child: OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              minimumSize: const Size(0, kListToolbarControlHeight),
              maximumSize:
                  const Size(double.infinity, kListToolbarControlHeight),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: selected ? scheme.primary : Colors.transparent,
              foregroundColor: selected ? scheme.onPrimary : scheme.onSurface,
              side: BorderSide(
                color: selected ? scheme.primary : scheme.outlineVariant,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: Text(
              label,
              style: const TextStyle(fontSize: 14, height: 1.2),
            ),
          ),
        );
      }

      final inStockChip = _onShelfIdsUnavailable
          ? null
          : filterChip(
              label: 'In stock',
              selected: _inStockOnly,
              onPressed: _toggleInStockOnly,
            );
      final pendingCount = _pendingReceiveMaterialIds.length;
      final toStockChip = pendingCount == 0
          ? null
          : filterChip(
              label: 'To stock ($pendingCount)',
              selected: _toStockOnly,
              onPressed: () {
                if (_toStockOnly) {
                  _clearToStockFilter();
                } else {
                  _activateToStockFilter();
                }
              },
            );
      final addButton = InventoryListActionButton(
        label: 'Add material',
        onPressed: _createMaterial,
      );
      if (stacked) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            search,
            const SizedBox(height: 12),
            Row(
              children: [
                if (inStockChip != null) ...[
                  inStockChip,
                  const SizedBox(width: 8),
                ],
                if (toStockChip != null) ...[
                  toStockChip,
                  const SizedBox(width: 8),
                ],
                Expanded(child: addButton),
              ],
            ),
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: search),
          if (inStockChip != null) ...[
            const SizedBox(width: 12),
            inStockChip,
          ],
          if (toStockChip != null) ...[
            const SizedBox(width: 8),
            toStockChip,
          ],
          const SizedBox(width: 12),
          addButton,
        ],
      );
    }

    final listColumn = workspaceContentFrame(
      Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.surface,
              border: Border(
                bottom: BorderSide(color: scheme.outlineVariant),
              ),
            ),
            child: buildToolbar(
              stacked: isNarrow || (usePanel && panelOpen),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _filtered.isEmpty
                    ? Center(
                        child: Text(
                          _materials.isEmpty
                              ? 'No materials yet.\nAdd one here, or from a purchase line.'
                              : _toStockOnly &&
                                      _searchController.text.trim().isEmpty
                                  ? 'Nothing waiting to stock.\nTurn off To stock to see the full catalog.'
                                  : _inStockOnly &&
                                          _searchController.text.trim().isEmpty
                                      ? 'Nothing in stock.\nTurn off In stock to see the full catalog.'
                                      : 'No materials match your search.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(8),
                        itemCount: _filtered.length,
                        itemBuilder: (context, index) {
                          final m = _filtered[index];
                          final selected = _selected?.id == m.id;
                          final q = _searchController.text.trim().toLowerCase();
                          final matchedLot = _firstMatchingLot(m, q);
                          final needsStock =
                              _pendingReceiveMaterialIds.contains(m.id);
                          return Card(
                            color:
                                selected ? scheme.secondaryContainer : null,
                            child: ListTile(
                              title: _buildListIdentityTitle(
                                m,
                                scheme,
                                titleStyle,
                              ),
                              subtitle: matchedLot != null
                                  ? Text('Lot $matchedLot', style: muted)
                                  : (needsStock
                                      ? Text(
                                          'Purchase to stock',
                                          style: muted?.copyWith(
                                            color: scheme.primary,
                                          ),
                                        )
                                      : null),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (needsStock)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: Icon(
                                        Icons.inventory_2_outlined,
                                        size: 18,
                                        color: scheme.primary,
                                      ),
                                    ),
                                  PopupMenuButton<String>(
                                    onSelected: (value) {
                                      if (value == 'history') {
                                        showMaterialHistoryDialog(
                                          context,
                                          material: m,
                                        );
                                      } else if (value == 'edit') {
                                        _editMaterial(m);
                                      } else if (value == 'merge') {
                                        _mergeMaterial(m);
                                      } else if (value == 'delete') {
                                        _deleteMaterial(m);
                                      }
                                    },
                                    itemBuilder: (context) => const [
                                      PopupMenuItem(
                                        value: 'history',
                                        child: Text('History'),
                                      ),
                                      PopupMenuItem(
                                        value: 'edit',
                                        child: Text('Edit'),
                                      ),
                                      PopupMenuItem(
                                        value: 'merge',
                                        child: Text('Merge into…'),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text('Delete'),
                                      ),
                                    ],
                                  ),
                                  Icon(
                                    Icons.chevron_right,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ],
                              ),
                              onTap: () => _selectMaterial(m),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
      maxWidth: usePanel && panelOpen
          ? kWorkspacePanelContentMaxWidth
          : kWorkspaceContentMaxWidth,
    );

    final historyPane = _buildHistoryPane(scheme);

    return WorkspaceScaffold(
      scaffoldKey: _scaffoldKey,
      appBar: AppBar(
        title: const Text('Material'),
        leading: workspaceMenuLeading(context),
      ),
      body: usePanel && panelOpen
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: listColumn),
                Expanded(
                  flex: 7,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: scheme.outlineVariant),
                      ),
                    ),
                    child: historyPane,
                  ),
                ),
              ],
            )
          : !usePanel && panelOpen
              ? Column(
                  children: [
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.arrow_back),
                      title: const Text('All materials'),
                      onTap: () => setState(() {
                        _selected = null;
                        _historyRecords = [];
                        _pieces = [];
                        _piecesUnavailable = false;
                      }),
                    ),
                    const Divider(height: 1),
                    Expanded(child: historyPane),
                  ],
                )
              : listColumn,
    );
  }

  static final _money = NumberFormat.currency(symbol: '\$');

  /// Parse numbers from a free-text size like `7×72`, `1.5" OD x 12"`, `0.5 x 4 x 12`.
  List<double> _parseSizeNumbers(String sizeLabel) {
    final cleaned = sizeLabel
        .replaceAll(RegExp(r'[""″]'), '')
        .replaceAll(RegExp(r'\b(od|id|in|inch|inches|mm)\b', caseSensitive: false), ' ');
    final matches = RegExp(r'(\d+(?:\.\d+)?)').allMatches(cleaned);
    return [
      for (final m in matches) double.tryParse(m.group(1)!) ?? double.nan,
    ].where((n) => n.isFinite && n > 0).toList();
  }

  /// Best-effort length in inches from size (last dimension for multi-part sizes).
  double? _lengthInchesFromSize(String sizeLabel) {
    final nums = _parseSizeNumbers(sizeLabel);
    if (nums.isEmpty) return null;
    return nums.last;
  }

  double? _costPerInch({
    required ShopMaterial m,
    required double unitCost,
    double? lineLengthIn,
  }) {
    final unit = m.unit.trim().toLowerCase();
    if (unit == 'in') return unitCost;
    if (unit == 'ft') return unitCost / 12;
    if (lineLengthIn != null &&
        lineLengthIn > 0 &&
        (unit == 'ea' || unit.isEmpty)) {
      return unitCost / lineLengthIn;
    }
    final len = _lengthInchesFromSize(m.sizeLabel);
    if (len != null && len > 0 && (unit == 'ea' || unit.isEmpty)) {
      return unitCost / len;
    }
    return null;
  }

  /// Price unit suffix for display. Empty for each (default) so we don't say
  /// both "each" and "/ea".
  String _priceUnitSuffix(String unit) {
    switch (unit.trim().toLowerCase()) {
      case '':
      case 'ea':
        return '';
      case 'ft':
        return '/ft';
      case 'in':
        return '/in';
      case 'lb':
        return '/lb';
      case 'kg':
        return '/kg';
      default:
        return '/${unit.trim()}';
    }
  }

  /// List row: bold grade, muted form, size on second line.
  Widget _buildListIdentityTitle(
    ShopMaterial m,
    ColorScheme scheme,
    TextStyle? base,
  ) {
    final grade = m.grade.trim();
    final form = materialFormLabel(m.form);
    final size = formatMaterialSizeForLabel(m.sizeLabel);
    final muted = base?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w400,
        ) ??
        TextStyle(color: scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            style: base,
            children: [
              if (grade.isNotEmpty)
                TextSpan(
                  text: grade,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              if (grade.isNotEmpty && form.isNotEmpty)
                TextSpan(text: '  ', style: muted),
              if (form.isNotEmpty) TextSpan(text: form, style: muted),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (size.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            size,
            style: muted,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }

  /// Detail header: grade hero, form secondary, size on its own line.
  Widget _buildDetailIdentityTitle(
    ShopMaterial m,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final grade = m.grade.trim();
    final form = materialFormLabel(m.form);
    final size = formatMaterialSizeForLabel(m.sizeLabel);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              if (grade.isNotEmpty)
                TextSpan(
                  text: grade,
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                  ),
                ),
              if (grade.isNotEmpty && form.isNotEmpty)
                TextSpan(
                  text: '  ·  ',
                  style: textTheme.titleMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w400,
                    height: 1.2,
                  ),
                ),
              if (form.isNotEmpty)
                TextSpan(
                  text: form,
                  style: textTheme.titleMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                  ),
                ),
            ],
          ),
        ),
        if (size.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            size,
            style: textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              height: 1.2,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ],
    );
  }

  /// Last / avg / $/in for the detail header price column. Null when no costs.
  _MaterialPriceSummary? _priceSummary(ShopMaterial m) {
    final costs = <double>[];
    double? lastLineLength;
    for (final record in _historyRecords) {
      final item = PurchaseItem.fromRecord(record);
      if (item.unitCost != null && item.unitCost! > 0) {
        costs.add(item.unitCost!);
        lastLineLength ??= item.lengthIn;
      }
    }
    if (costs.isEmpty) return null;

    final last = costs.first; // history sorted newest-first
    double? avg;
    if (costs.length > 1) {
      final computed = costs.reduce((a, b) => a + b) / costs.length;
      if ((computed - last).abs() / last > 0.02) {
        avg = computed;
      }
    }
    final unit = m.unit.trim().toLowerCase();
    // Avoid "Last $4.00/in" plus a duplicate "$4.00/in" line.
    // Prefer purchase-line Length over trailing number in catalog size.
    final perInch = unit == 'in'
        ? null
        : _costPerInch(
            m: m,
            unitCost: last,
            lineLengthIn: lastLineLength,
          );
    return _MaterialPriceSummary(
      last: last,
      avg: avg,
      perInch: perInch,
      unitSuffix: _priceUnitSuffix(m.unit),
    );
  }

  Widget _buildHistoryPane(ColorScheme scheme) {
    if (_selected == null) {
      return Center(
        child: Text(
          'Select a material to see purchase history.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    if (_loadingHistory) {
      return const Center(child: CircularProgressIndicator());
    }

    final selected = _selected!;
    final textTheme = Theme.of(context).textTheme;
    final notes = (selected.notes ?? '').trim();
    final mcmasterUrl = mcmasterProductUrl(selected.notes);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 12, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildDetailIdentityTitle(selected, scheme, textTheme),
                    const SizedBox(height: 6),
                    _buildHeaderFacts(scheme, selected, mcmasterUrl),
                    if (notes.isNotEmpty && mcmasterUrl == null) ...[
                      const SizedBox(height: 6),
                      Text(
                        notes,
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () => showMaterialHistoryDialog(
                  context,
                  material: selected,
                ),
                icon: const Icon(Icons.history, size: 18),
                label: const Text('History'),
              ),
              const SizedBox(width: 4),
              PopupMenuButton<String>(
                tooltip: 'More',
                icon: const Icon(Icons.more_vert),
                onSelected: (value) {
                  if (value == 'edit') {
                    _editMaterial(selected);
                  } else if (value == 'merge') {
                    _mergeMaterial(selected);
                  } else if (value == 'delete') {
                    _deleteMaterial(selected);
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'edit',
                    child: ListTile(
                      leading: Icon(Icons.edit_outlined),
                      title: Text('Edit material'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'merge',
                    child: ListTile(
                      leading: Icon(Icons.merge_type),
                      title: Text('Merge into…'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      leading: Icon(Icons.delete_outline, color: scheme.error),
                      title: Text(
                        'Delete material',
                        style: TextStyle(color: scheme.error),
                      ),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            children: [
              if (!_piecesUnavailable) ...[
                if (_purchasesToStock.isNotEmpty) ...[
                  _buildPurchasesToStockBanner(scheme, selected),
                  const SizedBox(height: 20),
                ],
                _sectionHeader(
                  scheme,
                  title: 'On shelf',
                  detail: _onHandSummary(),
                  action: _buildAddStockHeaderAction(scheme, selected),
                ),
                if (_onShelfPieces.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _buildPieceSelectionBar(scheme, selected),
                ],
                const SizedBox(height: 8),
                if (_onShelfPieces.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _purchasesToStock.isNotEmpty
                          ? 'Nothing on the shelf yet. Add a purchase above, or use Add stock for rem / odd pieces.'
                          : 'Nothing on the shelf. Add stock to log a piece and print its sticker.',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  )
                else
                  _listFrame(
                    scheme,
                    [
                      for (final piece in _onShelfPieces)
                        _buildPieceRow(scheme, selected, piece),
                    ],
                  ),
                const SizedBox(height: 28),
              ],
              _sectionHeader(
                scheme,
                title: 'Purchases',
                detail: _historyRecords.isEmpty
                    ? null
                    : '${_historyRecords.length} '
                        'line${_historyRecords.length == 1 ? '' : 's'}',
              ),
              const SizedBox(height: 8),
              if (_historyRecords.isEmpty)
                Text(
                  'No purchases linked to this material yet. Link it from a '
                  'purchase line, or edit or delete it from the ⋮ menu.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                )
              else
                _listFrame(
                  scheme,
                  [
                    for (final record in _historyRecords)
                      _buildPurchaseRow(scheme, record),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// One quiet line of price facts + McMaster link under the material title.
  Widget _buildHeaderFacts(
    ColorScheme scheme,
    ShopMaterial m,
    String? mcmasterUrl,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final labelStyle =
        textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final valueStyle = textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
    );
    final prices = _priceSummary(m);

    Widget fact(String label, String value) {
      return Text.rich(
        TextSpan(
          style: labelStyle,
          children: [
            TextSpan(text: '$label '),
            TextSpan(text: value, style: valueStyle),
          ],
        ),
      );
    }

    final facts = <Widget>[
      if (prices?.perInch != null)
        Text.rich(
          TextSpan(
            style: labelStyle,
            children: [
              TextSpan(text: _money.format(prices!.perInch!), style: valueStyle),
              const TextSpan(text: ' per inch'),
            ],
          ),
        ),
      if (prices != null)
        fact('Last paid', '${_money.format(prices.last)}${prices.unitSuffix}'),
      if (prices?.avg != null)
        fact('Avg', '${_money.format(prices!.avg!)}${prices.unitSuffix}'),
      if (mcmasterUrl != null)
        InkWell(
          onTap: () => launchUrl(
            Uri.parse(mcmasterUrl),
            mode: LaunchMode.externalApplication,
          ),
          child: Text(
            'McMaster ${mcmasterPartNumberFromText(m.notes) ?? ''}'.trim(),
            style: labelStyle?.copyWith(
              color: scheme.primary,
              decoration: TextDecoration.underline,
              decorationColor: scheme.primary,
            ),
          ),
        ),
    ];
    if (facts.isEmpty) {
      return Text('No purchase price yet', style: labelStyle);
    }
    return Wrap(spacing: 20, runSpacing: 4, children: facts);
  }

  Widget _buildPieceSelectionBar(ColorScheme scheme, ShopMaterial material) {
    final selected = _selectedOnShelfPieces;
    final onShelf = _onShelfPieces;
    final allSelected =
        onShelf.isNotEmpty && selected.length == onShelf.length;
    final totalIn =
        selected.fold<double>(0, (sum, p) => sum + p.lengthIn);
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: selected.isEmpty
            ? scheme.surfaceContainerHighest.withValues(alpha: 0.35)
            : scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              selected.isEmpty
                  ? 'Select pieces to use for one job'
                  : '${selected.length} selected · ${formatInchesValue(totalIn)} in',
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          OutlinedButton(
            onPressed: allSelected ? _clearPieceSelection : _selectAllOnShelf,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 40),
              fixedSize: const Size.fromHeight(40),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: Text(allSelected ? 'Clear' : 'Select all'),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: selected.isEmpty
                ? null
                : () => _useSelectedPiecesForJob(material),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              fixedSize: const Size.fromHeight(40),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            child: const Text('Use for job'),
          ),
        ],
      ),
    );
  }

  Future<void> _useSelectedPiecesForJob(ShopMaterial material) async {
    final pieces = _selectedOnShelfPieces;
    if (pieces.isEmpty) return;
    final ok = await showUseSelectedPiecesForJobDialog(
      context,
      material: material,
      pieces: pieces,
    );
    if (!ok || _selected == null) return;
    _clearPieceSelection();
    await _selectMaterial(_selected!);
    await _refreshOnShelfIds();
  }

  /// Add stock sized to the piece-row actions: left = Cut, right = ⋮.
  /// Width comes from an invisible copy of Cut + print + menu (same widgets).
  Widget _buildAddStockHeaderAction(
    ColorScheme scheme,
    ShopMaterial selected,
  ) {
    final measure = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: _pieceCutButtonWidth, height: 36),
        const SizedBox(width: 4),
        IconButton(
          onPressed: () {},
          icon: const Icon(Icons.print_outlined, size: 20),
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert, size: 20),
          itemBuilder: (_) => const [],
        ),
      ],
    );

    return Padding(
      // Same end inset as piece rows (`fromLTRB(..., 4, ...)`).
      padding: const EdgeInsets.only(right: 4),
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Opacity(opacity: 0, child: IgnorePointer(child: measure)),
          Positioned.fill(
            child: FilledButton.icon(
              onPressed: () => _addStock(selected),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add stock'),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                minimumSize: const Size(0, 40),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(
    ColorScheme scheme, {
    required String title,
    String? detail,
    Widget? action,
  }) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          title,
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: detail == null
              ? const SizedBox.shrink()
              : Text(
                  detail,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
        ),
        ?action,
      ],
    );
  }

  /// Rows inside one outlined frame, separated by hairlines (not a card per row).
  Widget _listFrame(ColorScheme scheme, List<Widget> rows) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0)
                Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
              rows[i],
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _addStock(ShopMaterial material) async {
    final piece = await showAddMaterialStockDialog(
      context,
      material: material,
    );
    if (piece == null || _selected == null) return;
    await _selectMaterial(_selected!);
    await _refreshOnShelfIds();
  }

  Future<void> _receivePurchaseToStock(
    ShopMaterial material,
    _PurchaseReceiveCandidate candidate,
  ) async {
    final pieces = await showReceivePurchaseToStockDialog(
      context,
      material: material,
      item: candidate.item,
      remainingQty: candidate.remainingQty,
      purchaseDate: candidate.purchaseDate,
      supplierName: candidate.supplierName,
    );
    if (pieces.isEmpty || _selected == null) return;
    await _selectMaterial(_selected!);
    await _refreshOnShelfIds();
    await _refreshPendingReceiveIds();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          pieces.length == 1
              ? 'Added 1 piece to stock'
              : 'Added ${pieces.length} pieces to stock',
        ),
        backgroundColor: Colors.green,
      ),
    );
  }

  Widget _buildPurchasesToStockBanner(
    ColorScheme scheme,
    ShopMaterial material,
  ) {
    final pending = _purchasesToStock;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            pending.length == 1
                ? 'Purchase ready to stock'
                : '${pending.length} purchases ready to stock',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            'Metal on a PO but not on the shelf yet. Add it when it arrives.',
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < pending.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _buildPurchaseToStockRow(scheme, material, pending[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildPurchaseToStockRow(
    ColorScheme scheme,
    ShopMaterial material,
    _PurchaseReceiveCandidate c,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final dateText = c.purchaseDate != null
        ? DateFormat.yMMMd().format(c.purchaseDate!)
        : 'No date';
    final len = c.item.lengthIn;
    final heat = (c.item.heatLot ?? '').trim();
    final bits = <String>[
      dateText,
      if ((c.supplierName ?? '').isNotEmpty) c.supplierName!,
      '${c.remainingQty} × ${len != null && len > 0 ? '${formatInchesValue(len)} in' : '? in'}',
      if (heat.isNotEmpty) 'Lot $heat',
    ];
    return Row(
      children: [
        Expanded(
          child: Text(
            bits.join(' · '),
            style: textTheme.bodyMedium,
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: () => _receivePurchaseToStock(material, c),
          child: const Text('Add to stock'),
        ),
      ],
    );
  }

  Future<void> _cutPiece(ShopMaterial material, MaterialPiece piece) async {
    final updated = await showCutMaterialPieceDialog(
      context,
      material: material,
      piece: piece,
    );
    if (updated == null || _selected == null) return;
    await _selectMaterial(_selected!);
    await _refreshOnShelfIds();
  }

  Future<void> _editPiece(ShopMaterial material, MaterialPiece piece) async {
    final updated = await showEditMaterialPieceDialog(
      context,
      material: material,
      piece: piece,
    );
    if (updated == null || _selected == null) return;
    await _selectMaterial(_selected!);
    await _refreshOnShelfIds();
  }

  Future<void> _duplicatePiece(
    ShopMaterial material,
    MaterialPiece piece,
  ) async {
    try {
      final created = await PocketBaseService().createMaterialPiece(
        materialId: material.id,
        lengthIn: piece.lengthIn,
        source: piece.source,
        locationNote: piece.locationNote,
        heatLot: piece.heatLot,
        purchaseItemId: piece.purchaseItemId,
        notes: piece.notes,
      );
      final newPiece = MaterialPiece.fromRecord(created);
      if (_selected != null) {
        await _selectMaterial(_selected!);
      }
      await _refreshOnShelfIds();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Duplicated as ${materialLabelCodeForSticker(newPiece.labelCode)}',
          ),
          backgroundColor: Colors.green,
        ),
      );
      await printOrPreviewMaterialLabel(
        context,
        material: material,
        piece: newPiece,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Duplicate failed: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _scrapPiece(ShopMaterial material, MaterialPiece piece) async {
    final ok = await showScrapMaterialPieceDialog(
      context,
      material: material,
      piece: piece,
    );
    if (!ok || _selected == null) return;
    await _selectMaterial(_selected!);
    await _refreshOnShelfIds();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Scrapped ${piece.labelCode}'),
        backgroundColor: Colors.green,
      ),
    );
  }

  Widget _buildPieceRow(
    ColorScheme scheme,
    ShopMaterial material,
    MaterialPiece piece,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final loc = (piece.locationNote ?? '').trim();
    final heat = (piece.heatLot ?? '').trim();
    final meta = [
      if (heat.isNotEmpty) 'Lot $heat',
      if (loc.isNotEmpty) loc,
    ].join('   ');
    final lengthText = Text(
      piece.lengthLabel,
      textAlign: TextAlign.right,
      style: textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    final code = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: 'Sticker code (${piece.labelCode})',
          child: Text(
            materialLabelCodeForSticker(piece.labelCode),
            style: textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w500,
              letterSpacing: 0.4,
            ),
          ),
        ),
        if (meta.isNotEmpty)
          Text(
            meta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
      ],
    );

    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton(
          onPressed: () => _cutPiece(material, piece),
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            minimumSize: const Size(_pieceCutButtonWidth, 0),
            fixedSize: const Size(_pieceCutButtonWidth, 36),
          ),
          child: const Text('Cut'),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Print sticker',
          onPressed: () => printOrPreviewMaterialLabel(
            context,
            material: material,
            piece: piece,
          ),
          icon: const Icon(Icons.print_outlined, size: 20),
        ),
        PopupMenuButton<String>(
          tooltip: 'More',
          icon: const Icon(Icons.more_vert, size: 20),
          onSelected: (value) {
            if (value == 'edit') {
              _editPiece(material, piece);
            } else if (value == 'duplicate') {
              _duplicatePiece(material, piece);
            } else if (value == 'scrap') {
              _scrapPiece(material, piece);
            }
          },
          itemBuilder: (context) => [
            const PopupMenuItem(
              value: 'edit',
              child: ListTile(
                leading: Icon(Icons.edit_outlined),
                title: Text('Edit piece'),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            const PopupMenuItem(
              value: 'duplicate',
              child: ListTile(
                leading: Icon(Icons.copy_outlined),
                title: Text('Duplicate piece'),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: 'scrap',
              child: ListTile(
                leading: Icon(Icons.delete_sweep_outlined, color: scheme.error),
                title: Text(
                  'Scrap piece',
                  style: TextStyle(color: scheme.error),
                ),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ],
    );

    final checked = _selectedPieceIds.contains(piece.id);

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
      child: Row(
        children: [
          Checkbox(
            value: checked,
            onChanged: (v) => _togglePieceSelected(piece.id, v),
          ),
          SizedBox(width: 72, child: lengthText),
          const SizedBox(width: 12),
          Expanded(child: code),
          const SizedBox(width: 8),
          actions,
        ],
      ),
    );
  }

  Widget _buildPurchaseRow(ColorScheme scheme, dynamic record) {
    final item = PurchaseItem.fromRecord(record);
    final purchaseData = _expandFirst(record.expand, 'purchase');
    final supplierData = () {
      try {
        final p = record.expand?['purchase'];
        final purchaseRec = (p is List && p.isNotEmpty) ? p.first : p;
        return _expandFirst(purchaseRec?.expand, 'supplier');
      } catch (_) {
        return null;
      }
    }();

    DateTime? date;
    final rawDate = purchaseData?['purchase_date'];
    if (rawDate != null) {
      date = DateTime.tryParse(rawDate.toString());
    }
    final supplier = (supplierData?['company_name'] ?? '').toString().trim();
    final heat = (item.heatLot ?? '').trim();
    final qty = item.quantity;
    final unit = item.unitCost;
    final lineTotal = unit != null ? qty * unit : null;
    final certs = item.millCertNames;
    final highlight = _highlightHeatLot != null &&
        heat.isNotEmpty &&
        heat.toLowerCase().contains(_highlightHeatLot!.toLowerCase());
    final textTheme = Theme.of(context).textTheme;
    final detailStyle =
        textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final detailBold = detailStyle?.copyWith(
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
    );

    final dateText = Text(
      date != null ? DateFormat.yMMMd().format(date) : 'No date',
      style: textTheme.bodyMedium?.copyWith(
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          supplier.isNotEmpty ? supplier : 'Unknown supplier',
          style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 2),
        Text.rich(
          TextSpan(
            style: detailStyle,
            children: [
              TextSpan(text: 'Qty $qty'),
              if (item.lengthIn != null && item.lengthIn! > 0) ...[
                const TextSpan(text: ' × '),
                TextSpan(
                  text: '${formatInchesValue(item.lengthIn!)} in',
                  style: detailBold,
                ),
              ],
              if (unit != null) ...[
                const TextSpan(text: ' at '),
                TextSpan(
                  text: _money.format(unit),
                  style: detailBold,
                ),
              ],
              if (lineTotal != null && qty != 1) ...[
                const TextSpan(text: ', '),
                TextSpan(text: _money.format(lineTotal), style: detailBold),
                const TextSpan(text: ' total'),
              ],
              if (heat.isNotEmpty) ...[
                const TextSpan(text: '     Lot '),
                TextSpan(text: heat, style: detailBold),
              ],
            ],
          ),
        ),
      ],
    );

    final certChips = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (var i = 0; i < certs.length; i++)
          Tooltip(
            message: certs[i],
            child: ActionChip(
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.picture_as_pdf_outlined, size: 16),
              label: Text(
                certs.length == 1 ? 'Mill cert' : 'Mill cert ${i + 1}',
              ),
              onPressed: () => _openMillCert(record, certs[i]),
            ),
          ),
      ],
    );

    final pending = _purchasesToStock
        .where((c) => c.item.id == item.id)
        .toList();

    return Material(
      color: highlight
          ? scheme.secondaryContainer.withValues(alpha: 0.55)
          : Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 560;
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _openPurchase(item.purchaseId),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: compact
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                dateText,
                                const SizedBox(height: 4),
                                details,
                                if (certs.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  certChips,
                                ],
                              ],
                            )
                          : Row(
                              children: [
                                SizedBox(width: 110, child: dateText),
                                Expanded(child: details),
                                if (certs.isNotEmpty) ...[
                                  const SizedBox(width: 12),
                                  certChips,
                                ],
                              ],
                            ),
                    ),
                  ),
                ),
                if (pending.isNotEmpty && _selected != null) ...[
                  const SizedBox(width: 4),
                  TextButton(
                    onPressed: () => _receivePurchaseToStock(
                      _selected!,
                      pending.first,
                    ),
                    child: const Text('Stock'),
                  ),
                ],
                Icon(
                  Icons.chevron_right,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          );
        },
      ),
    );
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
}

class _MaterialPriceSummary {
  const _MaterialPriceSummary({
    required this.last,
    required this.avg,
    required this.perInch,
    required this.unitSuffix,
  });

  final double last;
  final double? avg;
  final double? perInch;
  final String unitSuffix;
}

class _PurchaseReceiveCandidate {
  const _PurchaseReceiveCandidate({
    required this.item,
    required this.remainingQty,
    this.purchaseDate,
    this.supplierName,
  });

  final PurchaseItem item;
  final int remainingQty;
  final DateTime? purchaseDate;
  final String? supplierName;
}
