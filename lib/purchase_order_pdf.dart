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
}

class PurchaseOrderPdfData {
  PurchaseOrderPdfData({
    required this.poNumber,
    required this.poDate,
    required this.statusLabel,
    required this.currency,
    required this.supplierLines,
    required this.jobLabel,
    required this.shipTo,
    required this.notes,
    required this.lines,
    this.total,
  });

  final String poNumber;
  final DateTime poDate;
  final String statusLabel;
  final String currency;
  final List<String> supplierLines;
  final String jobLabel;
  final String shipTo;
  final String notes;
  final List<PurchaseOrderPdfLine> lines;
  final double? total;
}

Future<Uint8List> buildPurchaseOrderPdf(PurchaseOrderPdfData data) async {
  final logoBytes = await rootBundle.load('assets/ss_cadcam_logo.png');
  final logo = pw.MemoryImage(logoBytes.buffer.asUint8List());
  // Match packing slip date style (no comma) for sleeve docs.
  final dateFmt = DateFormat('MMM d yyyy');
  final baseData = await rootBundle.load('fonts/NotoSans-Regular.ttf');
  final boldData = await rootBundle.load('fonts/NotoSans-Bold.ttf');
  final base = pw.Font.ttf(baseData);
  final bold = pw.Font.ttf(boldData);
  final theme = pw.ThemeData.withFont(base: base, bold: bold);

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
        // Same trifold ticks as packing slips (letter → clear sleeve).
        buildBackground: (context) => _trifoldMarks(),
      ),
      build: (context) {
        // Keep header + meta in the top trifold panel so the items table
        // starts below the first fold (hidden when folded into a sleeve).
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
          _itemsTable(data),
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

/// Hairline fold ticks on the left edge (letter → three equal panels).
pw.Widget _trifoldMarks() {
  const markLen = 10.0;
  const markThickness = 0.45;
  final pageH = PdfPageFormat.letter.height;

  pw.Widget tick(double fromTop) => pw.Positioned(
        left: 0,
        top: fromTop - markThickness / 2,
        child: pw.Container(
          width: markLen,
          height: markThickness,
          color: PdfColors.grey400,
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
              'Supplier:',
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            if (data.supplierLines.isEmpty)
              pw.Text('—', style: const pw.TextStyle(fontSize: 10))
            else
              ...data.supplierLines.map(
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
            // Logo artwork already includes the company name.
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
        metaCell('PO #', data.poNumber),
        metaCell('JOB', data.jobLabel),
        metaCell('CURRENCY', data.currency),
      ],
    ),
  );
}

pw.Widget _shipToBlock(String shipTo) {
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        'Ship To:',
        style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
      ),
      pw.SizedBox(height: 4),
      ...shipTo.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).map(
            (line) => pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 1),
              child: pw.Text(line.trim(), style: const pw.TextStyle(fontSize: 10)),
            ),
          ),
    ],
  );
}

pw.Widget _itemsTable(PurchaseOrderPdfData data) {
  final unitHeader = 'UNIT (${data.currency})';
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.TableHelper.fromTextArray(
        headers: ['QTY', 'DESCRIPTION', unitHeader],
        data: [
          for (final line in data.lines)
            [
              '${line.quantity}',
              line.description,
              line.unitPrice == null
                  ? ''
                  : line.unitPrice!.toStringAsFixed(2),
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
          1: pw.Alignment.centerLeft,
          2: pw.Alignment.centerRight,
        },
        columnWidths: {
          0: const pw.FixedColumnWidth(40),
          1: const pw.FlexColumnWidth(4),
          2: const pw.FixedColumnWidth(70),
        },
        border: pw.TableBorder.all(color: PdfColors.grey600, width: 0.4),
        headerHeight: 22,
        cellPadding:
            const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      ),
      if (data.total != null) ...[
        pw.SizedBox(height: 8),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Total: \$${data.total!.toStringAsFixed(2)} ${data.currency}',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
        ),
      ],
    ],
  );
}
