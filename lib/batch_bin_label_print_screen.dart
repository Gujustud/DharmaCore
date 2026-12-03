import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'drawer_behavior.dart';
import 'label_print_service.dart';
import 'models.dart';
import 'pocketbase_service.dart';
import 'workspace_layout.dart';
import 'workspace_scaffold.dart';

/// Build bin labels for a numeric range and print them (desktop: one PDF dialog).
class BatchBinLabelPrintScreen extends StatefulWidget {
  const BatchBinLabelPrintScreen({super.key});

  @override
  State<BatchBinLabelPrintScreen> createState() =>
      _BatchBinLabelPrintScreenState();
}

class _BatchBinLabelPrintScreenState extends State<BatchBinLabelPrintScreen>
    with AutoOpenDrawerMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  @override
  GlobalKey<ScaffoldState> get scaffoldKey => _scaffoldKey;

  final _fromCtrl = TextEditingController(text: '170');
  final _toCtrl = TextEditingController(text: '200');

  bool _loading = false;
  bool _printing = false;
  String? _error;
  int _genDone = 0;
  int _genTotal = 0;

  List<_BinLabelRow> _rows = [];
  List<int> _emptyBins = [];
  List<int> _missingBins = [];

  @override
  void dispose() {
    _fromCtrl.dispose();
    _toCtrl.dispose();
    super.dispose();
  }

  Future<void> _preview() async {
    final from = int.tryParse(_fromCtrl.text.trim());
    final to = int.tryParse(_toCtrl.text.trim());
    if (from == null || to == null || from < 1 || to < from) {
      setState(() {
        _error = 'Enter a valid bin range (e.g. 170–200).';
        _rows = [];
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _rows = [];
      _emptyBins = [];
      _missingBins = [];
    });

    try {
      final pb = PocketBaseService();
      final locRecords = await pb.getLocations();
      final allLocations =
          locRecords.map((r) => Location.fromRecord(r)).toList();

      final byLeaf = <int, Location>{};
      for (final loc in allLocations) {
        final code =
            LabelPrintService.getBinCodeForLocation(loc, allLocations);
        final leaf = LabelPrintService.leafBinNumber(code);
        if (leaf == null || leaf < from || leaf > to) continue;
        // Prefer a location whose name looks like a bin when duplicates exist.
        final existing = byLeaf[leaf];
        final nameLower = loc.name.toLowerCase();
        final isBinish = nameLower.contains('bin') ||
            RegExp(r'^\d+$').hasMatch(loc.name.trim());
        if (existing == null || isBinish) {
          byLeaf[leaf] = loc;
        }
      }

      final tlRecords = await pb.getAllToolLocations();
      final toolsAtLoc = <String, List<String>>{};
      for (final r in tlRecords) {
        final locId = r.data['location']?.toString() ?? '';
        final toolId = r.data['tool']?.toString() ?? '';
        if (locId.isEmpty || toolId.isEmpty) continue;
        (toolsAtLoc[locId] ??= []).add(toolId);
      }

      final toolRecords = await pb.getTools();
      final toolNameById = <String, String>{};
      for (final r in toolRecords) {
        final t = Tool.fromRecord(r);
        toolNameById[t.id] = t.toolName;
      }

      final rows = <_BinLabelRow>[];
      final empty = <int>[];
      final missing = <int>[];

      for (var n = from; n <= to; n++) {
        final loc = byLeaf[n];
        if (loc == null) {
          missing.add(n);
          continue;
        }
        final toolIds = toolsAtLoc[loc.id] ?? const [];
        if (toolIds.isEmpty) {
          empty.add(n);
          continue;
        }
        final binCode =
            LabelPrintService.getBinCodeForLocation(loc, allLocations);
        // Stable order; unique tools if a bin has duplicates.
        final seen = <String>{};
        final before = rows.length;
        for (final id in toolIds) {
          if (!seen.add(id)) continue;
          final name = toolNameById[id];
          if (name == null || name.trim().isEmpty) continue;
          rows.add(
            _BinLabelRow(binNumber: n, binCode: binCode, toolName: name),
          );
        }
        if (rows.length == before) empty.add(n);
      }

      rows.sort((a, b) {
        final c = a.binNumber.compareTo(b.binNumber);
        if (c != 0) return c;
        return a.toolName.compareTo(b.toolName);
      });

      setState(() {
        _rows = rows;
        _emptyBins = empty;
        _missingBins = missing;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _print() async {
    if (_rows.isEmpty) return;
    setState(() {
      _printing = true;
      _genDone = 0;
      _genTotal = _rows.length;
      _error = null;
    });
    try {
      await LabelPrintService.printBinLabelsBatch(
        [
          for (final r in _rows)
            (toolName: r.toolName, binCode: r.binCode),
        ],
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _genDone = done;
              _genTotal = total;
            });
          }
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            kIsWeb
                ? 'Opened print dialog — ${_rows.length} labels. Choose PT-P910BT, 18 mm, Length ${LabelPrintService.targetLabelLengthMm.round()} mm.'
                : 'Sent ${_rows.length} labels to Brother printer.',
          ),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = '$e');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Print failed: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return WorkspaceScaffold(
      scaffoldKey: _scaffoldKey,
      currentRouteId: WorkspaceRoutes.settings,
      appBar: AppBar(
        title: const Text('Batch bin labels'),
        leading: workspaceMenuLeading(_scaffoldKey),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            kIsWeb
                ? 'Loads tools for each bin, builds one multi-page PDF, then opens the system print dialog so you can send the whole range to the P910 on this PC.'
                : 'Loads tools for each bin and prints labels in sequence over Bluetooth.',
            style: TextStyle(color: Colors.grey.shade700, fontSize: 14),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              SizedBox(
                width: 100,
                child: TextField(
                  controller: _fromCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'From',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  enabled: !_loading && !_printing,
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text('–'),
              ),
              SizedBox(
                width: 100,
                child: TextField(
                  controller: _toCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'To',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  enabled: !_loading && !_printing,
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: _loading || _printing ? null : _preview,
                child: _loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Preview'),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          if (_printing) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: _genTotal == 0 ? null : _genDone / _genTotal,
            ),
            const SizedBox(height: 8),
            Text('Building labels $_genDone / $_genTotal…'),
          ],
          if (_rows.isNotEmpty ||
              _emptyBins.isNotEmpty ||
              _missingBins.isNotEmpty) ...[
            const SizedBox(height: 20),
            Row(
              children: [
                Text(
                  '${_rows.length} label${_rows.length == 1 ? '' : 's'} ready',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _rows.isEmpty || _printing || _loading
                      ? null
                      : _print,
                  icon: const Icon(Icons.print),
                  label: Text(kIsWeb ? 'Print PDF…' : 'Print all'),
                ),
              ],
            ),
            if (_emptyBins.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Empty (skipped): ${_emptyBins.join(', ')}',
                style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
              ),
            ],
            if (_missingBins.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'No location named for: ${_missingBins.join(', ')}',
                style: TextStyle(color: Colors.orange.shade800, fontSize: 13),
              ),
            ],
            const SizedBox(height: 12),
            ..._rows.map(
              (r) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: SizedBox(
                  width: 56,
                  child: Text(
                    '${r.binNumber}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                title: Text(r.toolName),
                subtitle: Text('BIN code ${r.binCode}'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BinLabelRow {
  final int binNumber;
  final String binCode;
  final String toolName;

  _BinLabelRow({
    required this.binNumber,
    required this.binCode,
    required this.toolName,
  });
}
