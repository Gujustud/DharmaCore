import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'drawer_behavior.dart';
import 'list_toolbar_widgets.dart';
import 'models.dart';
import 'pocketbase_service.dart';
import 'purchase_order_detail_screen.dart';
import 'ui_breakpoints.dart';
import 'workspace_layout.dart';
import 'workspace_scaffold.dart';

class PurchaseOrdersScreen extends StatefulWidget {
  const PurchaseOrdersScreen({super.key});

  @override
  State<PurchaseOrdersScreen> createState() => _PurchaseOrdersScreenState();
}

class _PurchaseOrdersScreenState extends State<PurchaseOrdersScreen>
    with AutoOpenDrawerMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  @override
  GlobalKey<ScaffoldState> get scaffoldKey => _scaffoldKey;

  final _searchCtrl = TextEditingController();
  List<PurchaseOrder> _orders = [];
  List<PurchaseOrder> _filtered = [];
  PurchaseOrder? _selected;
  bool _creatingNew = false;
  Map<String, dynamic>? _duplicateSeed;
  bool _loading = true;

  bool get _panelOpen => _creatingNew || _selected != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final records = await PocketBaseService().getPurchaseOrders();
      final orders = records.map((r) => PurchaseOrder.fromRecord(r)).toList();
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _filtered = _applyFilter(orders);
        if (_selected != null) {
          PurchaseOrder? still;
          for (final o in orders) {
            if (o.id == _selected!.id) {
              still = o;
              break;
            }
          }
          _selected = still;
          if (_selected == null) _creatingNew = false;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error loading purchase orders: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  List<PurchaseOrder> _applyFilter(List<PurchaseOrder> source) {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return source;
    return source.where((o) {
      return o.poNumber.toLowerCase().contains(q) ||
          (o.supplierName ?? '').toLowerCase().contains(q) ||
          (o.jobNumber ?? '').toLowerCase().contains(q) ||
          o.status.toLowerCase().contains(q);
    }).toList();
  }

  void _closePanel() {
    setState(() {
      _selected = null;
      _creatingNew = false;
      _duplicateSeed = null;
    });
  }

  Future<void> _openOrder(PurchaseOrder order, {required bool usePanel}) async {
    if (usePanel) {
      setState(() {
        _selected = order;
        _creatingNew = false;
      });
      return;
    }
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PurchaseOrderDetailScreen(purchaseOrder: order),
      ),
    );
    if (saved == true) _load();
  }

  Future<void> _openNew({required bool usePanel}) async {
    if (usePanel) {
      setState(() {
        _selected = null;
        _creatingNew = true;
        _duplicateSeed = null;
      });
      return;
    }
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const PurchaseOrderDetailScreen(),
      ),
    );
    if (saved == true) _load();
  }

  String _statusLabel(String s) {
    switch (s) {
      case 'sent':
        return 'Sent';
      case 'closed':
        return 'Closed';
      default:
        return 'Draft';
    }
  }

  Widget _buildToolbar(bool isNarrow, {required bool usePanel}) {
    final search = InventoryListSearchField(
      controller: _searchCtrl,
      hintText: '',
      onChanged: (_) => setState(() => _filtered = _applyFilter(_orders)),
      decoration: inventoryListSearchDecoration(
        context,
        hintText: '',
      ).copyWith(
        suffixIcon: _searchCtrl.text.isNotEmpty
            ? inventoryListSearchClearButton(
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _filtered = _orders);
                },
              )
            : null,
      ),
    );
    final add = InventoryListActionButton(
      label: 'New PO',
      onPressed: () => _openNew(usePanel: usePanel),
    );

    if (isNarrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          search,
          const SizedBox(height: 12),
          add,
        ],
      );
    }

    return Row(
      children: [
        Expanded(child: search),
        const SizedBox(width: 12),
        add,
      ],
    );
  }

  Widget _buildOrderList({
    required bool usePanel,
    required TextStyle? titleStyle,
    required TextStyle? muted,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final dateFmt = DateFormat.yMMMd();
    final compactMaster = usePanel && _panelOpen;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_filtered.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.receipt_long_outlined,
              size: 48,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              _searchCtrl.text.trim().isNotEmpty
                  ? 'No purchase orders match your search.'
                  : 'No purchase orders yet.\nClick "New PO" above to get started.',
              textAlign: TextAlign.center,
              style: muted,
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: _filtered.length,
      itemBuilder: (context, index) {
        final o = _filtered[index];
        final selected =
            usePanel && !_creatingNew && _selected?.id == o.id;
        final poNumber = o.poNumber.isEmpty ? '(no number)' : o.poNumber;
        final supplier =
            o.supplierName?.isNotEmpty == true ? o.supplierName! : 'No supplier';
        final dateText = dateFmt.format(o.poDate);
        final statusText = _statusLabel(o.status);
        final jobText = (o.jobNumber != null && o.jobNumber!.isNotEmpty)
            ? 'Job ${o.jobNumber}'
            : null;
        final cur = o.currency == 'USD' ? 'USD' : 'CAD';
        final totalText = o.total != null
            ? 'Total: \$${o.total!.toStringAsFixed(2)} $cur'
            : (cur == 'USD' ? 'USD' : null);

        final refText = 'Ref: $poNumber';
        final hoverBits = <String>[
          supplier,
          dateText,
          refText,
          statusText,
          if (totalText != null) totalText,
          if (jobText != null) jobText,
        ];
        final hoverMessage = hoverBits.join('\n');

        Widget cardBody({required bool isWideCard}) {
          // Match Purchases: supplier first, Ref under / beside — not PO # first.
          if (compactMaster) {
            return Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        supplier,
                        style: titleStyle,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        refText,
                        style: muted,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            );
          }
          if (isWideCard) {
            return Row(
              children: [
                Expanded(
                  child: Text(
                    supplier,
                    style: titleStyle,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 16),
                Text(dateText, style: muted),
                const SizedBox(width: 20),
                Text(refText, style: muted),
                if (totalText != null) ...[
                  const SizedBox(width: 20),
                  Text(totalText, style: titleStyle),
                ] else ...[
                  const SizedBox(width: 20),
                  Text(statusText, style: muted),
                ],
                if (jobText != null) ...[
                  const SizedBox(width: 20),
                  Text(jobText, style: muted),
                ],
                const SizedBox(width: 10),
                Icon(
                  Icons.chevron_right,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(supplier, style: titleStyle),
                    const SizedBox(height: 4),
                    Text(dateText, style: muted),
                    Text(refText, style: muted),
                    if (totalText != null)
                      Text(totalText, style: titleStyle)
                    else
                      Text(statusText, style: muted),
                    if (jobText != null) Text(jobText, style: muted),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                color: scheme.onSurfaceVariant,
              ),
            ],
          );
        }

        return Card(
          color: selected ? scheme.secondaryContainer : null,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isWideCard = constraints.maxWidth >= 560;
              final tile = InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _openOrder(o, usePanel: usePanel),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: cardBody(isWideCard: isWideCard),
                ),
              );
              if (!compactMaster) return tile;
              return Tooltip(
                message: hoverMessage,
                waitDuration: const Duration(milliseconds: 400),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: scheme.outlineVariant),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                textStyle: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface,
                ),
                child: tile,
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildDetailPanel() {
    if (!_panelOpen) return const SizedBox.shrink();
    final key = _creatingNew
        ? 'new-${identityHashCode(_duplicateSeed)}'
        : (_selected?.id ?? 'x');
    return PurchaseOrderDetailScreen(
      key: ValueKey(key),
      purchaseOrder: _creatingNew ? null : _selected,
      duplicateSeed: _creatingNew ? _duplicateSeed : null,
      embedded: true,
      onDuplicate: (seed) {
        setState(() {
          _selected = null;
          _creatingNew = true;
          _duplicateSeed = seed;
        });
      },
      onClosed: () {
        _closePanel();
        _load();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final muted =
        textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final titleStyle =
        textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600);
    final width = MediaQuery.sizeOf(context).width;
    final isNarrow = width < 700;
    final usePanel = width >= kWorkspaceWideBreakpointPx;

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
            child: _buildToolbar(
              isNarrow || (usePanel && _panelOpen),
              usePanel: usePanel,
            ),
          ),
          Expanded(
            child: _buildOrderList(
              usePanel: usePanel,
              titleStyle: titleStyle,
              muted: muted,
            ),
          ),
        ],
      ),
      maxWidth: usePanel && _panelOpen
          ? kWorkspacePanelContentMaxWidth
          : kWorkspaceContentMaxWidth,
    );

    return WorkspaceScaffold(
      scaffoldKey: _scaffoldKey,
      appBar: AppBar(
        title: const Text('Purchase Orders'),
        leading: workspaceMenuLeading(context),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: usePanel && _panelOpen
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: listColumn),
                Expanded(flex: 7, child: _buildDetailPanel()),
              ],
            )
          : listColumn,
    );
  }
}
