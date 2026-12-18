import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'packing_slip_pdf.dart' show PackingSlipCompany;

class PurchaseOrderPdfLine {
  PurchaseOrderPdfLine({
    required this.quantity,
    required this.description,
    this.unitPrice,
  });

  final num quantity;
  final String description;
  final double? unitPrice;

  double? get lineTotal =>
      unitPrice == null ? null : quantity * unitPrice!;
}

class PurchaseOrderPdfData {
  PurchaseOrderPdfData({
    required this.poNumber,
    required this.poDate,
    required this.statusLabel,
    required this.currency,
    required this.supplierLines,
    required this.jobLabel,
    required this.orderReference,
    required this.shipTo,
    required this.notes,
    required this.lines,
    this.subtotal,
    this.gstAmount,
    this.pstAmount,
    this.grandTotal,
    this.deposit,
    this.balance,
  });

  final String poNumber;
  final DateTime poDate;
  final String statusLabel;
  final String currency;
  final List<String> supplierLines;
  final String jobLabel;
  final String orderReference;
  final String shipTo;
  final String notes;
  final List<PurchaseOrderPdfLine> lines;
  final double? subtotal;
  final double? gstAmount;
  final double? pstAmount;
  final double? grandTotal;
  final double? deposit;
  final double? balance;
}

Future<Uint8List> buildPurchaseOrderPdf(PurchaseOrderPdfData data) async {
  final logoBytes = await rootBundle.load('assets/ss_cadcam_logo.png');
  final logo = pw.MemoryImage(logoBytes.buffer.asUint8List());
  final dateFmt = DateFormat('MMM d yyyy');
  final moneyFmt = NumberFormat('#,##0.00');
  final baseData = await rootBundle.load('fonts/NotoSans-Regular.ttf');
  final boldData = await rootBundle.load('fonts/NotoSans-Bold.ttf');
  final base = pw.Font.ttf(baseData);
  final bold = pw.Font.ttf(boldData);
  final theme = pw.ThemeData.withFont(base: base, bold: bold);

  String money(double? v) {
    if (v == null) return '';
    return moneyFmt.format(v);
  }

  final doc = pw.Document(
    title: data.poNumber,
    author: PackingSlipCompany.name,
    theme: theme,
  );

  doc.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(0.5 * PdfPageFormat.inch),
        theme: theme,
        buildBackground: (context) => _trifoldMarks(),
      ),
      build: (context) {
        final topPanelH =
            PdfPageFormat.letter.height / 3 - 0.5 * PdfPageFormat.inch;
        return [
          pw.SizedBox(
            height: topPanelH,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                _header(logo, data),
                pw.SizedBox(height: 16),
                _metaRow(data, dateFmt),
              ],
            ),
          ),
          pw.SizedBox(height: 8),
          if (data.shipTo.trim().isNotEmpty) ...[
            _shipToBlock(data.shipTo.trim()),
            pw.SizedBox(height: 10),
          ],
          _itemsTable(data, money),
          if (data.subtotal != null) ...[
            pw.SizedBox(height: 10),
            _totalsBlock(data, money),
          ],
          if (data.notes.trim().isNotEmpty) ...[
            pw.SizedBox(height: 14),
            pw.Text(
              'Notes',
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              data.notes.trim(),
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
        ];
      },
      footer: (context) {
        if (context.pagesCount <= 1) return pw.SizedBox();
        return pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'PAGE: ${context.pageNumber}/${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 9),
          ),
        );
      },
    ),
  );

  return doc.save();
}

pw.Widget _trifoldMarks() {
  // Inset from the page edge so office printers can ink the fold ticks.
  const markInset = 16.0;
  const markLen = 18.0;
  const markThickness = 1.0;
  final pageH = PdfPageFormat.letter.height;

  pw.Widget tick(double fromTop) => pw.Positioned(
        left: markInset,
        top: fromTop - markThickness / 2,
        child: pw.Container(
          width: markLen,
          height: markThickness,
          color: PdfColors.grey700,
        ),
      );

  return pw.FullPage(
    ignoreMargins: true,
    child: pw.Stack(
      children: [
        tick(pageH / 3),
        tick(2 * pageH / 3),
      ],
    ),
  );
}

pw.Widget _header(pw.MemoryImage logo, PurchaseOrderPdfData data) {
  return pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'Purchase Order',
              style: pw.TextStyle(
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              'Ship To:',
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            if (data.supplierLines.isEmpty)
              pw.Text('—', style: const pw.TextStyle(fontSize: 10))
            else
              ..._splitProvincePostalLines(data.supplierLines).map(
                (line) => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 1),
                  child: pw.Text(line, style: const pw.TextStyle(fontSize: 10)),
                ),
              ),
          ],
        ),
      ),
      pw.SizedBox(width: 16),
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Image(logo, width: 220, height: 55, fit: pw.BoxFit.contain),
            pw.SizedBox(height: 8),
            ...PackingSlipCompany.addressLines.map(
              (l) => pw.Text(
                l,
                style: const pw.TextStyle(fontSize: 9),
                textAlign: pw.TextAlign.right,
              ),
            ),
            pw.Text(
              PackingSlipCompany.phone,
              style: const pw.TextStyle(fontSize: 9),
              textAlign: pw.TextAlign.right,
            ),
            pw.Text(
              PackingSlipCompany.email,
              style: const pw.TextStyle(fontSize: 9),
              textAlign: pw.TextAlign.right,
            ),
          ],
        ),
      ),
    ],
  );
}

pw.Widget _metaRow(PurchaseOrderPdfData data, DateFormat dateFmt) {
  pw.Widget metaCell(String label, String value) => pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              label,
              style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              value.isEmpty ? '-' : value,
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
        ),
      );

  return pw.Container(
    padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 6),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(color: PdfColors.grey700, width: 0.6),
    ),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        metaCell('DATE', dateFmt.format(data.poDate)),
        metaCell('PURCHASE ORDER', data.poNumber),
        metaCell('ORDER', data.orderReference),
        metaCell('JOB', data.jobLabel),
      ],
    ),
  );
}

pw.Widget _shipToBlock(String shipTo) {
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        'Return To:',
        style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
      ),
      pw.SizedBox(height: 4),
      ...shipTo.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).map(
            (line) => pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 1),
              child:
                  pw.Text(line.trim(), style: const pw.TextStyle(fontSize: 10)),
            ),
          ),
    ],
  );
}

/// Pull trailing "BC V6X 2P7" (province + postal) onto its own line.
List<String> _splitProvincePostalLines(List<String> lines) {
  final provPostal = RegExp(
    r'^(.*?)(?:,\s*)?\b('
    r'(?:BC|AB|SK|MB|ON|QC|NB|NS|PE|NL|YT|NT|NU)\s+'
    r'[A-CEGHJ-NPR-TVXY]\d[A-CEGHJ-NPR-TV-Z]\s?\d[A-CEGHJ-NPR-TV-Z]\d'
    r')\s*$',
    caseSensitive: false,
  );
  final out = <String>[];
  for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final m = provPostal.firstMatch(line);
    if (m == null) {
      out.add(line);
      continue;
    }
    final before = (m.group(1) ?? '').trim().replaceAll(RegExp(r',\s*$'), '');
    final rest = (m.group(2) ?? '').trim();
    if (before.isNotEmpty) out.add(before);
    if (rest.isNotEmpty) out.add(rest);
  }
  return out;
}

pw.Widget _itemsTable(
  PurchaseOrderPdfData data,
  String Function(double?) money,
) {
  return pw.TableHelper.fromTextArray(
    headers: const ['ITEM', 'QTY', 'DESCRIPTION', 'TOTAL'],
    data: [
      for (var i = 0; i < data.lines.length; i++)
        [
          '${i + 1}',
          '${data.lines[i].quantity}',
          data.lines[i].description,
          money(data.lines[i].lineTotal),
        ],
    ],
    headerStyle: pw.TextStyle(
      fontWeight: pw.FontWeight.bold,
      fontSize: 9,
      color: PdfColors.black,
    ),
    headerDecoration: const pw.BoxDecoration(color: PdfColors.white),
    cellStyle: const pw.TextStyle(fontSize: 9),
    cellAlignments: {
      0: pw.Alignment.center,
      1: pw.Alignment.center,
      2: pw.Alignment.centerLeft,
      3: pw.Alignment.centerRight,
    },
    columnWidths: {
      0: const pw.FixedColumnWidth(40),
      1: const pw.FixedColumnWidth(40),
      2: const pw.FlexColumnWidth(4),
      3: const pw.FixedColumnWidth(80),
    },
    border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.4),
    headerHeight: 22,
    cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
  );
}

pw.Widget _totalsBlock(
  PurchaseOrderPdfData data,
  String Function(double?) money,
) {
  pw.Widget row(String label, String value, {bool bold = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 3),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.end,
        children: [
          pw.SizedBox(
            width: 90,
            child: pw.Text(
              label,
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
              textAlign: pw.TextAlign.right,
            ),
          ),
          pw.SizedBox(width: 12),
          pw.SizedBox(
            width: 90,
            child: pw.Text(
              value,
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
              textAlign: pw.TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }

  final cur = data.currency;
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.end,
    children: [
      row('SUBTOTAL', '${money(data.subtotal)} $cur'),
      if (data.gstAmount != null)
        row('GST', '${money(data.gstAmount)} $cur'),
      if (data.pstAmount != null)
        row('PST', '${money(data.pstAmount)} $cur'),
      row('TOTAL', '${money(data.grandTotal)} $cur', bold: true),
      if (data.deposit != null) ...[
        row('DEPOSIT', '${money(data.deposit)} $cur'),
        row('BALANCE', '${money(data.balance)} $cur', bold: true),
      ],
    ],
  );
}
