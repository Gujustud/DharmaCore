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

  Widget _list({required bool usePanel}) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_filtered.isEmpty) {
      return const Center(child: Text('No purchase orders yet.'));
    }
    final dateFmt = DateFormat.yMMMd();
    return ListView.separated(
      itemCount: _filtered.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final o = _filtered[i];
        final selected = usePanel && _selected?.id == o.id && !_creatingNew;
        return ListTile(
          selected: selected,
          title: Text(
            o.poNumber.isEmpty ? '(no number)' : o.poNumber,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            [
              o.supplierName?.isNotEmpty == true ? o.supplierName! : 'No supplier',
              if (o.jobNumber != null && o.jobNumber!.isNotEmpty)
                'Job ${o.jobNumber}',
              dateFmt.format(o.poDate),
              _statusLabel(o.status),
            ].join(' · '),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openOrder(o, usePanel: usePanel),
        );
      },
    );
  }

  Widget _toolbar({required bool usePanel}) {
    final search = InventoryListSearchField(
      controller: _searchCtrl,
      hintText: 'Search PO #, supplier, job…',
      onChanged: (_) => setState(() => _filtered = _applyFilter(_orders)),
      decoration: inventoryListSearchDecoration(
        context,
        hintText: 'Search PO #, supplier, job…',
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
    return Row(
      children: [
        Expanded(child: search),
        const SizedBox(width: 12),
        add,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide =
        MediaQuery.sizeOf(context).width >= kWorkspaceWideBreakpointPx;
    final usePanel = wide;

    final listPane = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: _toolbar(usePanel: usePanel),
        ),
        Expanded(child: _list(usePanel: usePanel)),
      ],
    );

    Widget? panel;
    if (usePanel && _panelOpen) {
      panel = PurchaseOrderDetailScreen(
        key: ValueKey(_creatingNew ? 'new' : (_selected?.id ?? 'x')),
        purchaseOrder: _creatingNew ? null : _selected,
        embedded: true,
        onClosed: () {
          _closePanel();
          _load();
        },
      );
    }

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
      body: usePanel && panel != null
          ? Row(
              children: [
                SizedBox(width: 380, child: listPane),
                const VerticalDivider(width: 1),
                Expanded(child: panel),
              ],
            )
          : listPane,
    );
  }
}
